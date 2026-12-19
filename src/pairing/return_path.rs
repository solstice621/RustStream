//! A temporary reply socket. No third-party signaling service.
//! If the host is unreachable the exact same reply is delivered by paste.
use super::wire::{hash, Description};
use hbb_common::{
    futures::{stream::FuturesUnordered, StreamExt},
    sodiumoxide::{crypto::secretbox, randombytes::randombytes_into},
    tokio::{
        self,
        net::{lookup_host, UdpSocket},
        time::{timeout, Duration},
    },
    webrtc::WebRTCStream,
};
use std::net::{IpAddr, SocketAddr};
use stunclient::StunClient;

const DATAGRAM: usize = 4096;
const TARGETS: usize = 4;
const COMPACT: &[u8] = b"RB2.";

// The text encoding is only needed for copy/paste. Remove its base64
// overhead on constrained UDP paths without changing the signed transcript.
fn compact(packet: &str) -> Option<Vec<u8>> {
    if packet.len() <= 1200 || packet.len() > DATAGRAM {
        return None;
    }
    let bytes = crate::decode64(packet.strip_prefix("RA2.")?).ok()?;
    Some([COMPACT, &bytes].concat())
}

fn reply_text(packet: &[u8]) -> Option<String> {
    if packet.len() > DATAGRAM {
        return None;
    }
    if let Some(body) = packet.strip_prefix(COMPACT) {
        let text = format!("RA2.{}", crate::encode64(body));
        return (text.len() <= DATAGRAM).then_some(text);
    }
    if packet.starts_with(b"RA2.") {
        Some(std::str::from_utf8(packet).ok()?.to_owned())
    } else {
        None
    }
}

pub(super) async fn with_keepalive<T>(
    socket: &UdpSocket,
    server: SocketAddr,
    operation: impl std::future::Future<Output = T>,
) -> T {
    tokio::pin!(operation);
    tokio::select! {
        done = &mut operation => done,
        _ = maintain(socket, server) => operation.await,
    }
}

async fn maintain(socket: &UdpSocket, server: SocketAddr) {
    loop {
        tokio::time::sleep(Duration::from_secs(15)).await;
        // RFC 8489 Binding indication, zero attributes, no response.
        let mut indication = [0u8; 20];
        indication[..8].copy_from_slice(&[0, 0x11, 0, 0, 0x21, 0x12, 0xa4, 0x42]);
        randombytes_into(&mut indication[8..]);
        if socket.send_to(&indication, server).await.is_err() {
            hbb_common::log::debug!("Studio: UDP mapping keepalive stopped");
            break;
        }
    }
}

#[derive(Default)]
pub struct Inbox {
    pub(super) v4: Option<UdpSocket>,
    v6: Option<UdpSocket>,
    pub(super) mapped: Option<SocketAddr>,
    pub(super) stun: Option<SocketAddr>,
}

async fn mapping(socket: &UdpSocket) -> Option<(SocketAddr, SocketAddr)> {
    for server in WebRTCStream::default_stun_servers().into_iter() {
        let attempt = async {
            let remote = lookup_host(server).await.ok()?.find(SocketAddr::is_ipv4)?;
            StunClient::new(remote)
                .query_external_address_async(socket)
                .await
                .ok()
                .map(|addr| (addr, remote))
        };
        if let Ok(Some(addr)) = timeout(Duration::from_millis(850), attempt).await {
            return Some(addr);
        }
    }
    None
}

fn candidates(sdp: &str) -> impl Iterator<Item = (IpAddr, &str)> {
    sdp.lines().filter_map(|line| {
        let mut fields = line.strip_prefix("a=candidate:")?.split_ascii_whitespace();
        let ip = fields.nth(4)?.parse().ok()?;
        Some((ip, fields.nth(2)?))
    })
}

impl Inbox {
    pub async fn prepare(host: bool) -> Self {
        let v4 = UdpSocket::bind("0.0.0.0:0").await.ok();
        let v6 = if host {
            UdpSocket::bind("[::]:0").await.ok()
        } else {
            None
        };
        let mapped = match &v4 {
            Some(s) => mapping(s).await,
            None => None,
        };
        Self {
            v4,
            v6,
            mapped: mapped.map(|p| p.0),
            stun: mapped.map(|p| p.1),
        }
    }

    pub fn advertise(&self, offer: &mut Description) {
        if let Some(addr) = self.mapped {
            if addr.port() >= 1024 && candidates(&offer.sdp).any(|(ip, _)| ip == addr.ip()) {
                offer.returns.push(addr);
            }
        }
        if !offer.request.is_empty() {
            return;
        }
        for (ip, typ) in candidates(&offer.sdp) {
            if typ != "host" || offer.returns.len() >= TARGETS {
                continue;
            }
            let socket = if ip.is_ipv4() { &self.v4 } else { &self.v6 };
            if let Some(local) = socket.as_ref().and_then(|s| s.local_addr().ok()) {
                let addr = SocketAddr::new(ip, local.port());
                if !offer.returns.contains(&addr) {
                    offer.returns.push(addr);
                }
            }
        }
    }

    pub async fn receive(
        &self,
        share: &str,
        key: &secretbox::Key,
        expires: u64,
        lan: bool,
    ) -> String {
        let digest = hash(share);
        let receive = |socket| receive_valid(socket, &digest, key, expires, lan, self.stun);
        let answer = async {
            tokio::select! {
                answer = receive(&self.v4) => answer,
                answer = receive(&self.v6) => answer,
            }
        };
        if let (Some(socket), Some(server)) = (&self.v4, self.stun) {
            return with_keepalive(socket, server, answer).await;
        }
        answer.await
    }
}

async fn receive_valid(
    socket: &Option<UdpSocket>,
    digest: &str,
    key: &secretbox::Key,
    expires: u64,
    lan: bool,
    stun: Option<SocketAddr>,
) -> String {
    let Some(socket) = socket else {
        return std::future::pending().await;
    };
    let mut data = [0; DATAGRAM + 1];
    while let Ok((n, source)) = socket.recv_from(&mut data).await {
        let Some(text) = reply_text(&data[..n]) else {
            continue;
        };
        if let Ok(d) = Description::open(&text, key, digest, lan) {
            if d.expires == expires {
                // A tunneled socket can mislabel a peer datagram as coming from
                // our STUN server. Never send the reply digest to that server.
                if Some(source) == stun {
                    return text;
                }
                // Only receipt of a verified, invitation-bound reply is acknowledged.
                // This short digest controls the paste UI, never access to the stream.
                let receipt = hash(&text);
                for _ in 0..2 {
                    if socket.send_to(receipt.as_bytes(), source).await.is_err() {
                        break;
                    }
                }
                return text;
            }
        }
    }
    // A local socket error should leave the manual path available.
    std::future::pending().await
}

// Only send to addresses already admitted by the local ICE candidate filter.
// No hostnames, additional relays, or unbounded retries.
pub async fn send(offer: &Description, packet: &str) -> bool {
    if packet.len() > DATAGRAM || offer.returns.len() > TARGETS {
        return false;
    }
    let receipt = hash(packet);
    let mut attempts = FuturesUnordered::new();
    for &addr in &offer.returns {
        if addr.port() < 1024 || !candidates(&offer.sdp).any(|(ip, _)| ip == addr.ip()) {
            continue;
        }
        attempts.push(try_address(addr, packet, &receipt));
    }
    while let Some(accepted) = attempts.next().await {
        if accepted {
            return true;
        }
    }
    false
}

async fn try_address(addr: SocketAddr, packet: &str, receipt: &str) -> bool {
    let bind = if addr.is_ipv4() {
        "0.0.0.0:0"
    } else {
        "[::]:0"
    };
    let Ok(socket) = UdpSocket::bind(bind).await else {
        return false;
    };
    if socket.connect(addr).await.is_err() {
        return false;
    }
    let mut buffer = [0u8; 65];
    let binary = compact(packet);
    // Retain a text attempt for earlier Share 2 hosts.
    for (ms, legacy) in [(350, false), (800, true), (1850, false)] {
        let data = if legacy {
            packet.as_bytes()
        } else {
            binary.as_deref().unwrap_or(packet.as_bytes())
        };
        if socket.send(data).await.is_err() {
            if legacy && binary.is_some() {
                continue;
            }
            return false;
        }
        match timeout(Duration::from_millis(ms), socket.recv(&mut buffer)).await {
            Ok(Ok(n)) if &buffer[..n] == receipt.as_bytes() => return true,
            Ok(Err(_)) => return false,
            _ => {}
        }
    }
    false
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn compact_reply_preserves_transcript_and_size_limit() {
        let text = format!("RA2.{}", crate::encode64([0x81u8; 1050]));
        let frame = compact(&text).unwrap();
        assert!(frame.len() < 1200);
        assert_eq!(reply_text(&frame), Some(text.clone()));
        assert_eq!(reply_text(text.as_bytes()), Some(text));
        assert!(compact("RA2.abc").is_none());
        assert!(reply_text(&[COMPACT, &[0; DATAGRAM - 4]].concat()).is_none());
        assert!(reply_text(b"RS2.abc").is_none());
    }
}
