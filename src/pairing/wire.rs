//! Only authenticated, bounded session descriptions may reach the ICE agent.
use hbb_common::{
    anyhow::{anyhow, ensure},
    sodiumoxide::crypto::{secretbox, sign},
    ResultType,
};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::{
    net::IpAddr,
    time::{SystemTime, UNIX_EPOCH},
};

pub const MAX: usize = 49152;
pub const TTL: u64 = 300;
const SHARE: &str = "RS2.";
const REPLY: &str = "RA2.";

// The invitation is a bearer credential. Only the offer embeds the session
// key. Replies must authenticate under the host's original key.
pub fn share_key(text: &str) -> ResultType<secretbox::Key> {
    ensure!(text.len() <= MAX, "share limit");
    let (encoded, _) = text
        .strip_prefix(SHARE)
        .and_then(|s| s.split_once('.'))
        .ok_or_else(|| anyhow!("share format"))?;
    secretbox::Key::from_slice(&crate::decode64(encoded)?).ok_or_else(|| anyhow!("key"))
}

pub fn now() -> ResultType<u64> {
    Ok(SystemTime::now().duration_since(UNIX_EPOCH)?.as_secs())
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Description {
    pub expires: u64,
    pub request: String,
    pub public: [u8; 32],
    pub sdp: String,
    #[serde(skip)]
    pub local_ice: Option<std::net::SocketAddr>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub returns: Vec<std::net::SocketAddr>,
}

fn valid_address(ip: IpAddr, lan: bool) -> bool {
    match ip {
        IpAddr::V4(v) => {
            let [a, b, c, _] = v.octets();
            a > 0
                && a < 224
                && !v.is_loopback()
                && !v.is_link_local()
                // Benchmark space is often assigned to a synthetic tunnel
                // interface. It is neither a public route nor a LAN peer.
                && !(a == 198 && (b == 18 || b == 19))
                && !matches!((a,b,c), (192,0,2) | (198,51,100) | (203,0,113))
                && (lan || (!v.is_private() && !(a == 100 && (64..128).contains(&b))))
        }
        IpAddr::V6(v) => {
            let prefix = v.segments()[0];
            (prefix & 0xe000 == 0x2000 || (lan && prefix & 0xfe00 == 0xfc00))
                && !v.is_loopback()
                && !v.is_unspecified()
                && v.segments()[..2] != [0x2001, 0xdb8]
        }
    }
}

// Rebuild all candidates. In particular, never forward raddr (often a private IP),
// TCP candidates, hostnames, unknown extensions, or a relay address.
fn candidate(raw: &str, lan: bool) -> Option<String> {
    let mut it = raw.split_ascii_whitespace();
    let foundation = it.next()?;
    if foundation.len() > 32
        || !foundation
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'/' || b == b'+')
        || it.next()? != "1"
        || !it.next()?.eq_ignore_ascii_case("udp")
    {
        return None;
    }
    let priority = it.next()?.parse::<u32>().ok()?;
    let ip = it.next()?.parse::<IpAddr>().ok()?;
    let port = it.next()?.parse::<u16>().ok()?;
    if port < 1024 || !valid_address(ip, lan) || it.next()? != "typ" {
        return None;
    }
    let typ = it.next()?;
    let related = match typ {
        "host" => "",
        "srflx" if ip.is_ipv6() => " raddr :: rport 0",
        "srflx" => " raddr 0.0.0.0 rport 0",
        _ => return None,
    };
    Some(format!(
        "a=candidate:{foundation} 1 udp {priority} {ip} {port} typ {typ}{related}\r\n"
    ))
}

fn sanitize(sdp: &str, lan: bool) -> ResultType<String> {
    ensure!(sdp.len() <= 24576 && sdp.is_ascii(), "invalid SDP");
    let mut out = String::new();
    let mut count = 0;
    let mut media = 0;
    for line in sdp.lines() {
        ensure!(
            line.len() <= 1024 && !line.bytes().any(|b| b < 32),
            "invalid line"
        );
        if let Some(raw) = line.strip_prefix("a=candidate:") {
            if let Some(item) = candidate(raw, lan) {
                count += 1;
                ensure!(count <= 48, "candidate limit");
                out.push_str(&item);
            }
        } else {
            ensure!(
                !line.to_ascii_lowercase().contains("candidate") || line == "a=end-of-candidates",
                "invalid ICE attribute"
            );
            if line.starts_with("m=") {
                ensure!(
                    line.starts_with("m=application ") && line.contains("UDP/DTLS/SCTP"),
                    "data only"
                );
                media += 1;
            }
            out.push_str(line);
            out.push_str("\r\n");
        }
    }
    ensure!(count > 0 && media == 1, "no usable address");
    fingerprint(&out)?;
    Ok(out)
}

pub fn fingerprint(sdp: &str) -> ResultType<&str> {
    let mut attrs = sdp.lines().filter_map(|l| l.strip_prefix("a=fingerprint:"));
    let fp = attrs.next().ok_or_else(|| anyhow!("missing certificate"))?;
    let digest = fp
        .strip_prefix("sha-256 ")
        .ok_or_else(|| anyhow!("certificate algorithm"))?;
    ensure!(
        attrs.next().is_none()
            && digest.len() == 95
            && digest
                .split(':')
                .all(|p| p.len() == 2 && p.bytes().all(|b| b.is_ascii_hexdigit())),
        "invalid certificate"
    );
    Ok(fp)
}

fn ice_addresses<'a>(
    sdp: &'a str,
    kind: &'a str,
) -> impl Iterator<Item = std::net::SocketAddr> + 'a {
    sdp.lines().filter_map(move |l| {
        let mut it = l.strip_prefix("a=candidate:")?.split_ascii_whitespace();
        if !it.nth(2)?.eq_ignore_ascii_case("udp") {
            return None;
        }
        let ip: IpAddr = it.nth(1)?.parse().ok()?;
        let port = it.next()?.parse::<u16>().ok()?;
        if ip.is_ipv4() && valid_address(ip, true) && port >= 1024 && it.nth(1)? == kind {
            Some(std::net::SocketAddr::new(ip, port))
        } else {
            None
        }
    })
}

impl Description {
    pub fn public_return(&self) -> Option<std::net::SocketAddr> {
        let addr = *self.returns.first()?;
        (addr.port() >= 1024
            && valid_address(addr.ip(), false)
            && ice_addresses(&self.sdp, "srflx").any(|c| c.ip() == addr.ip()))
        .then_some(addr)
    }

    pub fn local(
        endpoint: &str,
        public: sign::PublicKey,
        request: String,
        expires: u64,
        lan: bool,
    ) -> ResultType<Self> {
        let bytes = crate::decode64(
            endpoint
                .strip_prefix("webrtc://")
                .ok_or_else(|| anyhow!("endpoint"))?,
        )?;
        let obj: serde_json::Value = serde_json::from_slice(&bytes)?;
        ensure!(
            obj["type"]
                == if request.is_empty() {
                    "offer"
                } else {
                    "answer"
                },
            "role"
        );
        let raw = obj["sdp"].as_str().unwrap_or_default();
        let local_ice = ice_addresses(raw, "host").next();
        Ok(Self {
            public: public.0,
            returns: Vec::new(),
            local_ice,
            request,
            expires,
            sdp: sanitize(raw, lan)?,
        })
    }

    pub fn endpoint(&self) -> String {
        let json = serde_json::json!({"type":if self.request.is_empty() {"offer"} else {"answer"}, "sdp":self.sdp,"ice_policy":"all"});
        format!("webrtc://{}", crate::encode64(json.to_string()))
    }

    pub fn seal(&self, key: &secretbox::Key) -> ResultType<String> {
        let nonce = secretbox::gen_nonce();
        let mut bytes = nonce.0.to_vec();
        bytes.extend(secretbox::seal(&serde_json::to_vec(self)?, &nonce, key));
        let body = crate::encode64(bytes);
        let text = if self.request.is_empty() {
            format!("{SHARE}{}.{body}", crate::encode64(key.as_ref()))
        } else {
            format!("{REPLY}{body}")
        };
        ensure!(text.len() <= MAX, "invite limit");
        Ok(text)
    }

    pub fn open(text: &str, key: &secretbox::Key, request: &str, lan: bool) -> ResultType<Self> {
        ensure!(text.len() <= MAX, "invite limit");
        let body = if request.is_empty() {
            let prefix = format!("{SHARE}{}.", crate::encode64(key.as_ref()));
            text.strip_prefix(&prefix)
        } else {
            text.strip_prefix(REPLY)
        };
        let bytes = crate::decode64(body.ok_or_else(|| anyhow!("format"))?)?;
        ensure!(
            bytes.len() >= secretbox::NONCEBYTES + secretbox::MACBYTES,
            "truncated"
        );
        let (nonce, body) = bytes.split_at(secretbox::NONCEBYTES);
        let nonce = secretbox::Nonce::from_slice(nonce).ok_or_else(|| anyhow!("nonce"))?;
        let clear = secretbox::open(body, &nonce, key).map_err(|_| anyhow!("authentication"))?;
        let mut d: Self = serde_json::from_slice(&clear)?;
        let now = now()?;
        ensure!(
            d.expires > now && d.expires <= now + TTL + 30 && d.request == request,
            "expired or mismatched"
        );
        d.sdp = sanitize(&d.sdp, lan)?;
        Ok(d)
    }
}

pub fn hash(text: &str) -> String {
    hex::encode(Sha256::digest(text.as_bytes()))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn exclude_tunnel_and_private_addresses_from_public_candidates() {
        for ip in [
            "198.18.0.1",
            "198.19.255.254",
            "192.0.2.1",
            "203.0.113.1",
            "2001:db8::1",
        ] {
            assert!(!valid_address(ip.parse().unwrap(), true));
        }
        for ip in ["192.168.1.2", "10.0.0.1", "100.64.0.1", "fd00::1"] {
            assert!(!valid_address(ip.parse().unwrap(), false));
            assert!(valid_address(ip.parse().unwrap(), true));
        }
    }
    #[test]
    fn alternate_target_must_match_public_reflexive_ip() {
        let mut d = Description {
            expires: 0,
            public: [0; 32],
            local_ice: None,
            request: String::new(),
            returns: vec!["1.2.3.4:3456".parse().unwrap()],
            sdp: "a=candidate:1 1 udp 1 1.2.3.4 4321 typ host\r\n".into(),
        };
        assert_eq!(d.public_return(), None);
        d.sdp = d.sdp.replace("typ host", "typ srflx");
        assert_eq!(d.public_return(), Some(d.returns[0]));
        for addr in ["1.2.3.5:3456", "1.2.3.4:80", "10.1.1.1:3456"] {
            d.returns[0] = addr.parse().unwrap();
            assert_eq!(d.public_return(), None);
        }
    }
}
