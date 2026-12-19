//! Some tunnels make a STUN-mapped socket receive-only for peer traffic and
//! report the STUN endpoint as its source. Keep ICE/DTLS intact: after normal
//! ICE gets a head start, offer an extra local candidate backed by separate
//! public send and receive sockets. Neither socket sends to recv_from's source.
use super::{
    return_path::{with_keepalive, Inbox},
    wire::Description,
};
use hbb_common::{
    anyhow::ensure,
    log,
    sodiumoxide::{crypto::secretbox, randombytes::randombytes},
    tokio::{
        self,
        net::UdpSocket,
        sync::Notify,
        time::{sleep, timeout, Duration, Instant},
    },
    webrtc::WebRTCStream,
    ResultType,
};
use sha2::{Digest, Sha256};
use std::{net::SocketAddr, sync::Arc};

const LIMIT: usize = 2048;
const CHALLENGE: u8 = 1;
const ECHO: u8 = 2;
const MEDIA: u8 = 3;

pub(super) fn offer(
    inbox: Inbox,
    local: &Description,
    remote: &Description,
    stream: &WebRTCStream,
    key: &secretbox::Key,
    transcript: &str,
) -> Arc<Notify> {
    let verified = Arc::new(Notify::new());
    let (Some(peer), Some(mapped), Some(target)) =
        (local.local_ice, inbox.mapped, remote.public_return())
    else {
        return verified;
    };
    if local.public_return() != Some(mapped) || mapped == target {
        return verified;
    }
    let (Some(rx), Some(server)) = (inbox.v4, inbox.stun) else {
        return verified;
    };
    let derive = |side: u8| {
        let mut h = Sha256::new();
        h.update(b"RustStream/split-udp/v1");
        h.update(key.as_ref());
        h.update(transcript);
        h.update([side]);
        secretbox::Key(h.finalize().into())
    };
    let side = u8::from(local.request.is_empty());
    let (outgoing, incoming) = (derive(side), derive(1 - side));
    let mut pc = stream.clone();
    let proof = verified.clone();
    tokio::spawn(async move {
        // A closed or already open WebRTC session needs no new candidates.
        tokio::select! {
            _ = pc.wait_connected(0) => return,
            _ = sleep(Duration::from_millis(1100)) => {}
        }
        let path = run(&rx, target, peer, &mut pc, outgoing, incoming, proof);
        if with_keepalive(&rx, server, path).await.is_err() {
            log::debug!("Studio: alternate UDP path unavailable");
        }
    });
    verified
}

async fn send(tx: &UdpSocket, key: &secretbox::Key, kind: u8, data: &[u8]) -> ResultType<()> {
    let packet = seal(key, kind, data);
    tx.send(&packet).await?;
    Ok(())
}

fn seal(key: &secretbox::Key, kind: u8, data: &[u8]) -> Vec<u8> {
    let nonce = secretbox::gen_nonce();
    let mut packet = nonce.0.to_vec();
    let body = [&[kind][..], data].concat();
    packet.extend(secretbox::seal(&body, &nonce, key));
    packet
}

fn open(frame: &[u8], key: &secretbox::Key) -> Option<Vec<u8>> {
    if frame.len() < secretbox::NONCEBYTES + secretbox::MACBYTES + 1 {
        return None;
    }
    let (header, body) = frame.split_at(secretbox::NONCEBYTES);
    secretbox::open(body, &secretbox::Nonce::from_slice(header)?, key).ok()
}

async fn run(
    rx: &UdpSocket,
    target: SocketAddr,
    peer: SocketAddr,
    pc: &mut WebRTCStream,
    outgoing: secretbox::Key,
    incoming: secretbox::Key,
    proof: Arc<Notify>,
) -> ResultType<()> {
    let tx = UdpSocket::bind("0.0.0.0:0").await?;
    tx.connect(target).await?;
    // The peer for the internal socket comes only from our own gathered SDP.
    let local = UdpSocket::bind(SocketAddr::new(peer.ip(), 0)).await?;
    local.connect(peer).await?;
    let challenge = randombytes(16);
    let mut incoming_packet = [0u8; LIMIT + 64];
    let mut outgoing_packet = [0u8; LIMIT + 1];
    let mut tick = tokio::time::interval(Duration::from_millis(350));
    tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
    let started = Instant::now();
    let mut active = false;
    let mut health = tokio::time::interval(Duration::from_secs(2));
    let mut proofs = 0;
    let mut last_media = started;
    loop {
        tokio::select! {
            _ = tick.tick(), if !active => {
                if started.elapsed() >= Duration::from_secs(21) { return Ok(()); }
                send(&tx, &outgoing, CHALLENGE, &challenge).await?;
            }
            _ = health.tick() => {
                match timeout(Duration::from_millis(1), pc.wait_connected(0)).await {
                    Ok(Err(_)) => return Ok(()),
                    Ok(Ok(_)) if !active || last_media.elapsed() > Duration::from_secs(20) => return Ok(()),
                    _ if !pc.is_secured() && started.elapsed() > Duration::from_secs(40) => return Ok(()),
                    _ => {}
                }
            }
            got = rx.recv_from(&mut incoming_packet) => {
                let (n, _) = got?;
                let Some(body) = open(&incoming_packet[..n], &incoming) else { continue };
                match body.split_first() {
                    Some((&CHALLENGE, nonce)) if nonce.len() == 16 && proofs < 64 => {
                        proofs += 1;
                        send(&tx, &outgoing, ECHO, nonce).await?;
                    }
                    Some((&ECHO, nonce)) if !active && nonce == challenge.as_slice() => {
                        let here = local.local_addr()?;
                        let candidate = serde_json::json!({
                            "candidate": format!("candidate:8801 1 udp 16777215 {} {} typ host", here.ip(), here.port()),
                            "sdpMid": "0", "sdpMLineIndex": 0
                        });
                        pc.add_remote_ice_candidate(&candidate.to_string()).await?;
                        log::info!("Studio: bidirectional alternate UDP path verified");
                        proof.notify_one();
                        active = true;
                    }
                    Some((&MEDIA, packet)) if active && packet.len() <= LIMIT => {
                        last_media = Instant::now();
                        local.send(packet).await?;
                    }
                    _ => {}
                }
            }
            got = local.recv(&mut outgoing_packet), if active => {
                let n = got?;
                ensure!(n <= LIMIT, "oversized local RTC packet");
                send(&tx, &outgoing, MEDIA, &outgoing_packet[..n]).await?;
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn alternate_path_rejects_corruption_and_wrong_key() {
        crate::init_sodium();
        let key = secretbox::gen_key();
        let mut frame = seal(&key, MEDIA, b"rtc");
        assert_eq!(open(&frame, &key).unwrap(), b"\x03rtc");
        assert!(open(&frame, &secretbox::gen_key()).is_none());
        assert!(open(&frame[..16], &key).is_none());
        frame[0] ^= 1;
        assert!(open(&frame, &key).is_none());
    }
}
