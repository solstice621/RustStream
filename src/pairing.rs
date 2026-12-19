//! Serverless signaling for native desktop Studio. No ID lookup or relay fallback.
mod return_path;
mod split_udp;
mod wire;

use base::config::keys;
use hbb_common::{
    anyhow::{anyhow, ensure},
    bail,
    config::{self, Config},
    sodiumoxide::crypto::{secretbox, sign},
    tokio::{
        self,
        sync::{mpsc, oneshot},
        time::{timeout, Duration},
    },
    webrtc::WebRTCStream,
    ResultType, Stream,
};
use serde_json::{json, Value};
use std::sync::{Mutex, Once};
use wire::{hash, now, Description, TTL};

pub fn policy() {
    config::BUILTIN_SETTINGS.write().unwrap().extend([
        (keys::OPTION_REGISTER_DEVICE.to_string(), "N".into()),
        (keys::OPTION_HIDE_NETWORK_SETTINGS.to_string(), "Y".into()),
        (keys::OPTION_HIDE_REMOTE_PRINTER_SETTINGS.to_string(), "Y".into()),
    ]);
    config::HARD_SETTINGS.write().unwrap().extend([
        ("disable-account".to_string(), "Y".into()),
        ("disable-ab".to_string(), "Y".into()),
    ]);
    let mut opts = config::OVERWRITE_SETTINGS.write().unwrap();
    for (k, v) in [
        (keys::OPTION_LIVE_MODE_DEFAULT, "Y"),
        (keys::OPTION_ICE_SERVERS, ""),
        (keys::OPTION_DIRECT_SERVER, "N"),
        (keys::OPTION_ENABLE_CHECK_UPDATE, "N"),
        (keys::OPTION_ALLOW_AUTO_UPDATE, "N"),
    ] {
        opts.insert(k.into(), v.into());
    }
}

#[derive(Default)]
struct Hub {
    view: Value,
    worker: Option<mpsc::UnboundedSender<Job>>,
    input: Option<mpsc::Sender<String>>,
    cancel: Option<oneshot::Sender<()>>,
    ready: Option<(String, Stream)>,
}
lazy_static::lazy_static! {
    static ref HUB: Mutex<Hub> = Default::default();
}
struct Job {
    id: String,
    host: bool,
    lan: bool,
    invite: String,
    input: mpsc::Receiver<String>,
    cancelled: Option<oneshot::Receiver<()>>,
}

// The existing Flutter async thread owns the runtime; window engines share this process.
pub fn start() {
    static START: Once = Once::new();
    START.call_once(|| {
        let (tx, rx) = mpsc::unbounded_channel();
        HUB.lock().unwrap().worker = Some(tx);
        crate::server::check_zombie();
        std::thread::spawn(move || run(rx));
    });
}
#[tokio::main(flavor = "multi_thread", worker_threads = 2)]
async fn run(mut inbox: mpsc::UnboundedReceiver<Job>) {
    let mut used = std::collections::HashMap::new();
    while let Some(mut job) = inbox.recv().await {
        if !job.host {
            let t = now().unwrap_or_default();
            used.retain(|_, until| *until > t);
            let digest = hash(&job.invite);
            if used.contains_key(&digest) || used.len() >= 128 {
                show(&job.id, json!({"phase":"error","error":"replay"}));
                continue;
            }
            if open_invitation(&job).is_err() {
                show(&job.id, json!({"phase":"error","error":"invalid"}));
                continue;
            }
            used.insert(digest, t + TTL + 30);
        }
        tokio::spawn(async move {
            let Some(cancel) = job.cancelled.take() else {
                return;
            };
            let result = tokio::select! {
                biased;
                _=cancel=>return,
                r=timeout(Duration::from_secs(TTL),pair(&mut job))=>r,
            };
            match result {
                Ok(Ok(stream)) => deliver(job, stream).await,
                Ok(Err(e)) => {
                    let reason = match e.to_string().as_str() {
                        "no usable address" => "address",
                        "invalid answer" => "invalid",
                        "verification failed" => "verify",
                        "expired" => "expired",
                        _ => "network",
                    };
                    show(&job.id, json!({"phase":"error","error":reason}));
                }
                Err(_) => {
                    show(&job.id, json!({"phase":"error","error":"expired"}));
                }
            }
        });
    }
}

pub fn status() -> String {
    HUB.lock().unwrap().view.to_string()
}

fn show(id: &str, mut value: Value) -> bool {
    let mut hub = HUB.lock().unwrap();
    if hub.view["id"] != id {
        return false;
    }
    value["id"] = json!(id);
    hub.view = value;
    true
}

pub fn command(text: &str) -> ResultType<()> {
    ensure!(text.len() <= wire::MAX + 512, "Invalid pairing command");
    let v: Value = serde_json::from_str(text).map_err(|_| anyhow!("Invalid pairing command"))?;
    let op = v["op"].as_str().unwrap_or_default();
    let mut hub = HUB.lock().unwrap();
    if op == "host" || op == "join" {
        ensure!(
            matches!(hub.view["phase"].as_str(), None | Some("error" | "done")),
            "Pairing in progress"
        );
        let host = op == "host";
        ensure!(
            if host {
                can_host()
            } else {
                !config::is_incoming_only()
            },
            "Pairing unavailable"
        );
        let id = uuid::Uuid::new_v4().simple().to_string();
        let (tx, rx) = mpsc::channel(1);
        let (cancel, cancelled) = oneshot::channel();
        let job = Job {
            id: id.clone(),
            host,
            lan: v["lan"] == true,
            invite: v["invite"].as_str().unwrap_or_default().trim().into(),
            input: rx,
            cancelled: Some(cancelled),
        };
        hub.worker
            .as_ref()
            .ok_or_else(|| anyhow!("Studio not ready"))?
            .send(job)
            .map_err(|_| anyhow!("Studio unavailable"))?;
        hub.input = Some(tx);
        hub.cancel = Some(cancel);
        hub.view = json!({"id":id,"phase":"gather","host":host});
        return Ok(());
    }
    ensure!(
        hub.view["id"].is_string() && v["id"] == hub.view["id"],
        "Stale pairing"
    );
    if op == "cancel" {
        hub.cancel.take();
        hub.input.take();
        hub.ready.take();
        hub.view = Value::Null;
        return Ok(());
    }
    let input = match op {
        "answer" if hub.view["phase"] == "invite" => {
            let answer = v["answer"].as_str().unwrap_or_default().trim();
            let share = hub.view["packet"]
                .as_str()
                .ok_or_else(|| anyhow!("missing share"))?;
            // Do not consume the pending invitation on an accidental paste.
            let d = Description::open(
                answer,
                &wire::share_key(share)?,
                &hash(share),
                hub.view["lan"] == true,
            )
            .map_err(|_| anyhow!("Invalid reply"))?;
            ensure!(hub.view["expires"] == d.expires, "Invalid reply");
            answer.to_owned()
        }
        _ => bail!("Invalid pairing state"),
    };
    hub.input
        .as_ref()
        .ok_or_else(|| anyhow!("Pairing closed"))?
        .try_send(input)
        .map_err(|_| anyhow!("Pairing closed"))?;
    let id = hub.view["id"].clone();
    hub.view = json!({"phase":"waiting","id":id});
    Ok(())
}

fn can_host() -> bool {
    !config::is_outgoing_only() && !Config::get_bool_option("stop-service")
}

pub fn take_viewer(peer: &str) -> ResultType<Stream> {
    let mut h = HUB.lock().unwrap();
    ensure!(
        h.ready.as_ref().map(|(id, _)| id.as_str()) == Some(peer),
        "请通过 RustStream 一次性邀请重新连接"
    );
    let (_, stream) = h.ready.take().ok_or_else(|| anyhow!("Already used"))?;
    ensure!(
        stream.is_webrtc() && stream.is_secured(),
        "Pairing required"
    );
    h.view = json!({"id":h.view["id"],"phase":"done"});
    Ok(stream)
}

async fn deliver(job: Job, stream: Stream) {
    if job.host {
        if !can_host() || !show(&job.id, json!({"phase":"done"})) {
            return;
        }
        let addr = stream.local_addr();
        if crate::server::create_tcp_connection(
            crate::server::CLIENT_SERVER.clone(),
            stream,
            addr,
            false,
            Default::default(),
        )
        .await
        .is_err()
        {
            show(&job.id, json!({"phase":"error","error":"network"}));
        }
    } else {
        let peer = format!("live{}", uuid::Uuid::new_v4().simple());
        {
            let mut hub = HUB.lock().unwrap();
            if hub.view["id"] != job.id {
                return;
            }
            hub.view = json!({"phase":"ready","id":job.id,"peer":peer});
            hub.ready = Some((peer, stream));
        }
        tokio::time::sleep(Duration::from_secs(30)).await;
        let mut hub = HUB.lock().unwrap();
        if hub.view["id"] == job.id && hub.ready.take().is_some() {
            hub.view = json!({"phase":"error","id":job.id,"error":"expired"});
        }
    }
}

fn open_invitation(job: &Job) -> ResultType<(secretbox::Key, Description)> {
    let key = wire::share_key(&job.invite)?;
    let d = Description::open(&job.invite, &key, "", job.lan)?;
    Ok((key, d))
}

async fn pair(job: &mut Job) -> ResultType<Stream> {
    ensure!(!WebRTCStream::has_turn_server(), "unexpected relay policy");
    let (pk, sk) = sign::gen_keypair();
    let (key, offer, expires) = if job.host {
        (secretbox::gen_key(), None, now()? + TTL)
    } else {
        let (key, d) = open_invitation(job)?;
        let expires = d.expires;
        (key, Some(d), expires)
    };
    let remote = offer
        .as_ref()
        .map(Description::endpoint)
        .unwrap_or_default();
    let mut stream = Stream::WebRTC(WebRTCStream::new(&remote, false, 15000).await?);
    let Stream::WebRTC(w) = &mut stream else {
        bail!("transport")
    };
    w.set_max_packet_length(512);
    let (endpoint, inbox) = tokio::join!(
        timeout(Duration::from_secs(15), w.get_local_endpoint()),
        return_path::Inbox::prepare(job.host),
    );
    let endpoint = endpoint??;
    let request = if job.host {
        String::new()
    } else {
        hash(&job.invite)
    };
    let mut local = Description::local(&endpoint, pk, request, expires, job.lan)?;
    inbox.advertise(&mut local);
    let packet = local.seal(&key)?;
    let transcript_for = |invite: &str, answer: &str| {
        format!("RustStream/pair/v2/{}/{}", hash(invite), hash(answer))
    };
    let (other, transcript) = if let Some(d) = offer {
        let transcript = transcript_for(&job.invite, &packet);
        let proof = split_udp::offer(inbox, &local, &d, w, &key, &transcript);
        let deadline = expires.min(now()? + 25);
        show(&job.id, json!({"phase":"connecting"}));
        let connected = w.wait_connected(25000);
        tokio::pin!(connected);
        tokio::select! {
            result = &mut connected => result?,
            _ = proof.notified() => connected.await?,
            accepted = return_path::send(&d, &packet) => {
                ensure!(now()? < deadline, "expired");
                if !accepted {
                    show(&job.id, json!({"phase":"answer","packet":packet,"expires":deadline}));
                }
                connected.await?;
            }
        }
        (d, transcript)
    } else {
        show(
            &job.id,
            json!({"phase":"invite","packet":packet,"expires":expires,"lan":job.lan}),
        );
        let answer = tokio::select! {
            biased;
            manual=job.input.recv()=>manual.ok_or_else(||anyhow!("closed"))?,
            direct=inbox.receive(&packet,&key,expires,job.lan)=>direct,
        };
        show(&job.id, json!({"phase":"waiting"}));
        let d = Description::open(&answer, &key, &hash(&packet), job.lan)
            .map_err(|_| anyhow!("invalid answer"))?;
        ensure!(d.expires == expires, "invalid answer");
        w.set_remote_endpoint(&d.endpoint()).await?;
        let transcript = transcript_for(&packet, &answer);
        split_udp::offer(inbox, &local, &d, w, &key, &transcript);
        w.wait_connected(25000).await?;
        (d, transcript)
    };
    ensure!(now()? < expires, "expired");
    ensure!(
        w.is_relayed().await == Some(false)
            && w.local_dtls_fingerprint().await? == wire::fingerprint(&local.sdp)?
            && w.remote_dtls_fingerprint().await? == wire::fingerprint(&other.sdp)?,
        "verification failed"
    );
    verify(
        w,
        job.host,
        &transcript,
        &sk,
        &sign::PublicKey(other.public),
        expires,
    )
    .await?;
    w.set_key(key);
    w.set_max_packet_length(usize::MAX);
    Ok(stream)
}

// Sharing a valid key grants viewing access. Each endpoint must still
// prove possession of its ephemeral signing key on the bound DTLS channel.
async fn verify(
    w: &mut WebRTCStream,
    host: bool,
    transcript: &str,
    sk: &sign::SecretKey,
    pk: &sign::PublicKey,
    expires: u64,
) -> ResultType<()> {
    let proof = |is_host: bool| format!("{transcript}/{}", if is_host { "host" } else { "viewer" });
    w.send_raw(sign::sign(proof(host).as_bytes(), sk)).await?;
    let incoming = w
        .next_timeout(10000)
        .await
        .ok_or_else(|| anyhow!("closed"))??;
    let verified = sign::verify(&incoming, pk).map_err(|_| anyhow!("verification failed"))?;
    ensure!(verified == proof(!host).as_bytes(), "verification failed");
    ensure!(now()? < expires, "expired");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn stub(host: bool) -> (Job, mpsc::Sender<String>) {
        let (tx, input) = mpsc::channel(1);
        let (_, cancelled) = oneshot::channel();
        (
            Job {
                id: "loopback".into(),
                host,
                lan: true,
                invite: String::new(),
                input,
                cancelled: Some(cancelled),
            },
            tx,
        )
    }

    #[test]
    fn forged_expired_and_cross_session_answers_are_rejected() {
        crate::init_sodium();
        let key = secretbox::gen_key();
        let mut d=Description{expires:now().unwrap()+120,public:[0;32],returns:vec![],local_ice:None,request:"session".into(),sdp:format!("m=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=fingerprint:sha-256 {}\r\na=candidate:1 1 udp 100 192.168.1.2 5000 typ host\r\n",vec!["A0";32].join(":"))};
        let msg = d.seal(&key).unwrap();
        assert!(Description::open(&msg, &key, "session", true).is_ok());
        assert!(Description::open(&msg, &key, "another", true).is_err());
        assert!(Description::open(&msg, &key, "session", false).is_err());
        assert!(Description::open(&msg, &secretbox::gen_key(), "session", true).is_err());
        let mut bad = msg.clone();
        bad.replace_range(10..11, if &msg[10..11] == "A" { "B" } else { "A" });
        assert!(Description::open(&bad, &key, "session", true).is_err());
        d.expires = now().unwrap() - 1;
        assert!(Description::open(&d.seal(&key).unwrap(), &key, "session", true).is_err());
    }

    #[tokio::test]
    async fn automatic_return_then_manual_fallback_both_deliver_data() {
        connect(true, true).await;
        connect(false, true).await;
    }

    #[tokio::test]
    #[ignore = "requires public UDP mapping and hairpin reachability; run in isolation"]
    async fn public_only_pair_transfers_data_both_ways() {
        connect(true, false).await;
    }

    async fn connect(automatic: bool, lan: bool) {
        crate::init_sodium();
        let (mut host, host_tx) = stub(true);
        let (mut viewer, _viewer_tx) = stub(false);
        host.lan = lan;
        viewer.lan = lan;
        HUB.lock().unwrap().view = json!({"id":host.id});
        let mut host_fut = Box::pin(pair(&mut host));

        let mut view;
        {
            tokio::select! {
                res=&mut host_fut=>panic!("host failed: {:?}",res.err()),
                _=wait_phase("invite")=>{}
            }
        }
        view = HUB.lock().unwrap().view.clone();
        viewer.invite = view["packet"].as_str().unwrap().into();
        assert!(view.get("key").is_none());
        assert!(viewer.invite.starts_with("RS2."));
        let (_, desc) = open_invitation(&viewer).unwrap();
        assert!(desc.local_ice.is_none());
        if !lan {
            assert!(desc
                .sdp
                .lines()
                .filter(|l| l.starts_with("a=candidate:"))
                .all(|l| {
                    let address = l
                        .split_ascii_whitespace()
                        .nth(4)
                        .unwrap()
                        .parse::<std::net::IpAddr>()
                        .unwrap();
                    match address {
                        std::net::IpAddr::V4(ip) => !ip.is_private() && !ip.is_loopback(),
                        std::net::IpAddr::V6(ip) => ip.segments()[0] & 0xe000 == 0x2000,
                    }
                }));
        }
        let mut viewer_fut = Box::pin(pair(&mut viewer));
        if !automatic {
            tokio::select! {
                res=&mut viewer_fut=>panic!("viewer failed: {:?}",res.err()),
                _=wait_phase("answer")=>{}
            }
            view = HUB.lock().unwrap().view.clone();
            let reply = view["packet"].as_str().unwrap();
            assert!(reply.starts_with("RA2."));
            assert!(wire::share_key(reply).is_err());
            host_tx.send(reply.to_owned()).await.unwrap();
        }
        let (mut a, mut b) = timeout(Duration::from_secs(18), async {
            tokio::try_join!(host_fut, viewer_fut)
        })
        .await
        .unwrap()
        .unwrap();
        assert!(a.is_secured() && b.is_secured());
        a.send_raw(b"studio".to_vec()).await.unwrap();
        assert_eq!(&b.next_timeout(3000).await.unwrap().unwrap()[..], b"studio");
        if !lan {
            let payload = hbb_common::sodiumoxide::randombytes::randombytes(65536);
            {
                let (from, to) = (&mut a, &mut b);
                from.send_raw(payload.clone()).await.unwrap();
                assert_eq!(&to.next_timeout(8000).await.unwrap().unwrap()[..], payload);
                to.send_raw(payload.clone()).await.unwrap();
                assert_eq!(
                    &from.next_timeout(8000).await.unwrap().unwrap()[..],
                    payload
                );
            }
        }
        HUB.lock().unwrap().ready = Some(("session".into(), b));
        assert!(take_viewer("other").is_err());
        assert!(take_viewer("session").is_ok());
        assert!(take_viewer("session").is_err());
    }

    async fn wait_phase(phase: &str) {
        timeout(Duration::from_secs(28), async {
            while HUB.lock().unwrap().view["phase"] != phase {
                tokio::time::sleep(Duration::from_millis(10)).await;
            }
        })
        .await
        .unwrap();
    }
}
