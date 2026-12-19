//! Manual signaling for native desktop Studio. No ID lookup or relay fallback.
mod wire;

use base::config::keys;
use hbb_common::{
    anyhow::{anyhow, ensure},
    bail,
    config::{self, Config},
    sodiumoxide::{
        crypto::{secretbox, sign},
        randombytes::randombytes,
    },
    tokio::{
        self,
        sync::{mpsc, oneshot},
        time::{timeout, Duration},
    },
    webrtc::WebRTCStream,
    ResultType, Stream,
};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::sync::{Mutex, Once};
use wire::{hash, now, Description, TTL};

pub fn policy() {
    config::BUILTIN_SETTINGS.write().unwrap().extend([
        (keys::OPTION_REGISTER_DEVICE.to_string(), "N".into()),
        (keys::OPTION_HIDE_NETWORK_SETTINGS.to_string(), "Y".into()),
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
    key: String,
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
            key: v["key"].as_str().unwrap_or_default().trim().into(),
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
            v["answer"].as_str().unwrap_or_default().trim().to_string()
        }
        "confirm" if hub.view["phase"] == "verify" && v["code"] == hub.view["code"] => "yes".into(),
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
    let key =
        secretbox::Key::from_slice(&crate::decode64(&job.key)?).ok_or_else(|| anyhow!("key"))?;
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
    job.key.clear();
    let remote = offer
        .as_ref()
        .map(Description::endpoint)
        .unwrap_or_default();
    let mut stream = Stream::WebRTC(WebRTCStream::new(&remote, false, 15000).await?);
    let Stream::WebRTC(w) = &mut stream else {
        bail!("transport")
    };
    w.set_max_packet_length(512);
    let endpoint = timeout(Duration::from_secs(15), w.get_local_endpoint()).await??;
    let request = if job.host {
        String::new()
    } else {
        hash(&job.invite)
    };
    let local = Description::local(&endpoint, pk, request, expires, job.lan)?;
    let packet = local.seal(&key)?;
    let (other, invite, answer) = if let Some(d) = offer {
        show(
            &job.id,
            json!({"phase":"answer","packet":packet,"expires":expires.min(now()?+25)}),
        );
        (d, job.invite.clone(), packet)
    } else {
        show(
            &job.id,
            json!({"phase":"invite","packet":packet,"key":crate::encode64(key.0),"expires":expires}),
        );
        let answer = job.input.recv().await.ok_or_else(|| anyhow!("closed"))?;
        let d = Description::open(&answer, &key, &hash(&packet), job.lan)
            .map_err(|_| anyhow!("invalid answer"))?;
        ensure!(d.expires == expires, "invalid answer");
        w.set_remote_endpoint(&d.endpoint()).await?;
        (d, packet, answer)
    };
    w.wait_connected(25000).await?;
    ensure!(now()? < expires, "expired");
    ensure!(
        w.is_relayed().await == Some(false)
            && w.local_dtls_fingerprint().await? == wire::fingerprint(&local.sdp)?
            && w.remote_dtls_fingerprint().await? == wire::fingerprint(&other.sdp)?,
        "verification failed"
    );
    let transcript = format!("RustStream/pair/v1/{}/{}", hash(&invite), hash(&answer));
    verify(
        w,
        job,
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

async fn read(w: &mut WebRTCStream) -> ResultType<Vec<u8>> {
    Ok(w.next_timeout(120000)
        .await
        .ok_or_else(|| anyhow!("closed"))??
        .to_vec())
}

// Commit before revealing randomness so even a party controlling signaling cannot
// choose its contribution after seeing the other side's comparison code.
async fn verify(
    w: &mut WebRTCStream,
    job: &mut Job,
    transcript: &str,
    sk: &sign::SecretKey,
    pk: &sign::PublicKey,
    expires: u64,
) -> ResultType<()> {
    let role = if job.host { 0u8 } else { 1 };
    let random = randombytes(32);
    let proof = |side: u8, nonce: &[u8]| {
        let mut h = Sha256::new();
        h.update(transcript.as_bytes());
        h.update([side]);
        h.update(nonce);
        h.finalize().to_vec()
    };
    w.send_raw(sign::sign(&proof(role, &random), sk)).await?;
    let commitment =
        sign::verify(&read(w).await?, pk).map_err(|_| anyhow!("verification failed"))?;
    w.send_raw(random.clone()).await?;
    let peer = read(w).await?;
    ensure!(
        peer.len() == 32 && commitment == proof(role ^ 1, &peer),
        "verification failed"
    );
    let (a, b) = if job.host {
        (random, peer)
    } else {
        (peer, random)
    };
    let mut h = Sha256::new();
    h.update(transcript.as_bytes());
    h.update(a);
    h.update(b);
    let digest = h.finalize();
    let code = format!(
        "{:08}",
        u64::from_be_bytes(digest[..8].try_into()?) % 100_000_000
    );
    show(
        &job.id,
        json!({"phase":"verify","code":code,"host":job.host,"expires":expires}),
    );
    ensure!(
        job.input.recv().await.as_deref() == Some("yes") && now()? < expires,
        "expired"
    );
    let approval = |side| [b"approved".as_slice(), &[side], &digest[..]].concat();
    w.send_raw(sign::sign(&approval(role), sk)).await?;
    ensure!(
        sign::verify(&read(w).await?, pk).ok() == Some(approval(role ^ 1)) && now()? < expires,
        "verification failed"
    );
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
                key: String::new(),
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
        let mut d=Description{expires:now().unwrap()+120,public:[0;32],request:"session".into(),sdp:format!("m=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=fingerprint:sha-256 {}\r\na=candidate:1 1 udp 100 192.168.1.2 5000 typ host\r\n",vec!["A0";32].join(":"))};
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
    async fn manual_pair_requires_both_approvals_and_delivers_data() {
        crate::init_sodium();
        let (mut host, host_tx) = stub(true);
        let (mut viewer, viewer_tx) = stub(false);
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
        viewer.key = view["key"].as_str().unwrap().into();
        let mut viewer_fut = Box::pin(pair(&mut viewer));
        tokio::select! {
            res=&mut viewer_fut=>panic!("viewer failed: {:?}",res.err()),
            _=wait_phase("answer")=>{}
        }
        view = HUB.lock().unwrap().view.clone();
        host_tx
            .send(view["packet"].as_str().unwrap().into())
            .await
            .unwrap();
        tokio::select! {
            res=&mut host_fut=>panic!("host failed: {:?}",res.err()),
            res=&mut viewer_fut=>panic!("viewer failed: {:?}",res.err()),
            _=wait_phase("verify")=>{}
        }
        let code = HUB.lock().unwrap().view["code"].clone();
        host_tx.send("yes".into()).await.unwrap();
        tokio::select! {
            res=&mut host_fut=>panic!("early host: {:?}",res.err()),
            res=&mut viewer_fut=>panic!("early viewer: {:?}",res.err()),
            _=tokio::time::sleep(Duration::from_millis(300))=>{}
        }
        assert_eq!(code, HUB.lock().unwrap().view["code"]);
        viewer_tx.send("yes".into()).await.unwrap();
        let (mut a, mut b) = timeout(Duration::from_secs(5), async {
            tokio::try_join!(host_fut, viewer_fut)
        })
        .await
        .unwrap()
        .unwrap();
        assert!(a.is_secured() && b.is_secured());
        a.send_raw(b"studio".to_vec()).await.unwrap();
        assert_eq!(&b.next_timeout(3000).await.unwrap().unwrap()[..], b"studio");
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
