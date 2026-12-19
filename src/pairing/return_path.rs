//! A temporary reply socket. No third-party signaling service.
//! If the host is unreachable the exact same reply is delivered by paste.
use super::wire::{hash, Description};
use hbb_common::{
    futures::{stream::FuturesUnordered, StreamExt},
    sodiumoxide::crypto::secretbox,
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

#[derive(Default)]
pub struct Inbox {
    v4: Option<UdpSocket>,
    v6: Option<UdpSocket>,
    mapped: Option<SocketAddr>,
}

async fn mapping(socket: &UdpSocket) -> Option<SocketAddr> {
    for server in WebRTCStream::default_stun_servers().into_iter().take(2) {
        let attempt = async {
            let remote = lookup_host(server).await.ok()?.find(SocketAddr::is_ipv4)?;
            StunClient::new(remote)
                .query_external_address_async(socket)
                .await
                .ok()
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
        if !host {
            return Self::default();
        }
        let v4 = UdpSocket::bind("0.0.0.0:0").await.ok();
        let v6 = UdpSocket::bind("[::]:0").await.ok();
        let mapped = match &v4 {
            Some(s) => mapping(s).await,
            None => None,
        };
        Self { v4, v6, mapped }
    }

    pub fn advertise(&self, offer: &mut Description) {
        if let Some(addr) = self.mapped {
            if addr.port() >= 1024 && candidates(&offer.sdp).any(|(ip, _)| ip == addr.ip()) {
                offer.returns.push(addr);
            }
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
        let receive = |socket| receive_valid(socket, &digest, key, expires, lan);
        tokio::select! {
            answer=receive(&self.v4)=>answer,
            answer=receive(&self.v6)=>answer,
        }
    }
}

async fn receive_valid(
    socket: &Option<UdpSocket>,
    digest: &str,
    key: &secretbox::Key,
    expires: u64,
    lan: bool,
) -> String {
    let Some(socket) = socket else {
        return std::future::pending().await;
    };
    let mut data = [0; DATAGRAM + 1];
    while let Ok((n, source)) = socket.recv_from(&mut data).await {
        if n > DATAGRAM || !data[..n].starts_with(b"RA2.") {
            continue;
        }
        let Ok(text) = std::str::from_utf8(&data[..n]) else {
            continue;
        };
        if let Ok(d) = Description::open(text, key, digest, lan) {
            if d.expires == expires {
                // Only receipt of a verified, invitation-bound reply is acknowledged.
                // This short digest controls the paste UI, never access to the stream.
                let receipt = hash(text);
                for _ in 0..2 {
                    if socket.send_to(receipt.as_bytes(), source).await.is_err() {
                        break;
                    }
                }
                return text.to_owned();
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
    for ms in [350, 800, 1850] {
        if socket.send(packet.as_bytes()).await.is_err() {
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
