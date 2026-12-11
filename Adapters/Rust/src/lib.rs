//! Blocking, per-worker client for the GPU Coordinator v1 protocol on macOS.
use std::fs::{self, File, OpenOptions};
use std::io::{self, Write};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

fn unix() -> f64 {
    SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_secs_f64()
}

pub struct Client {
    id: String,
    root: PathBuf,
    _lease: File,
    cached: u8,
    refresh: Instant,
}

impl Client {
    /// Drop the client to unregister. Continue unpaced if registration fails.
    pub fn begin(id: &str, root: impl AsRef<Path>) -> io::Result<Self> {
        if id.is_empty() || id.len() > 48 || !id.as_bytes()[0].is_ascii_lowercase()
            || !id.bytes().all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-')
        {
            return Err(io::Error::new(io::ErrorKind::InvalidInput, "invalid app ID"));
        }
        let root = root.as_ref().to_owned();
        fs::DirBuilder::new().recursive(true).mode(0o700).create(&root)?;
        let lease = OpenOptions::new().create(true).truncate(false).read(true).write(true)
            .mode(0o600).open(root.join(format!("client-{id}.lock")))?;
        lease.try_lock_shared().map_err(io::Error::from)?;
        Ok(Self { id: id.to_owned(), root, _lease: lease, cached: 100, refresh: Instant::now() })
    }

    fn read(&self) -> Option<u8> {
        let data = fs::read(self.root.join("state.json")).ok()?;
        let state: serde_json::Value = serde_json::from_slice(&data).ok()?;
        let age = unix() - state["timestamp"].as_f64()?;
        let n = state["targets"][&self.id].as_u64()?;
        if state["version"] == 1 && (0.0..=2.0).contains(&age) && (1..=100).contains(&n) {
            return Some(n as u8);
        }
        None
    }

    pub fn budget(&mut self) -> u8 {
        if Instant::now() >= self.refresh {
            self.cached = self.read().unwrap_or(100);
            self.refresh = Instant::now() + Duration::from_millis(50);
        }
        self.cached
    }

    pub fn report(&self, rate: f64) -> io::Result<()> {
        if !(rate > 0.0 && rate <= 1e6) { return Ok(()); }
        let path = self.root.join(format!("rate-{}", self.id));
        let temp = path.with_extension(format!("{}.tmp", std::process::id()));
        let mut file = OpenOptions::new().create_new(true).write(true).mode(0o600).open(&temp)?;
        let result = writeln!(file, "{} {}", unix(), rate).and_then(|_| fs::rename(&temp, path));
        if result.is_err() { let _ = fs::remove_file(temp); }
        result
    }

    /// Call after the batch completes, including any asynchronous GPU barrier.
    pub fn rest(&mut self, cost: Duration, cancelled: impl Fn() -> bool) {
        let start = Instant::now();
        while !cancelled() {
            let share = f64::from(self.budget());
            let left = cost.as_secs_f64() * (100.0-share)/share - start.elapsed().as_secs_f64();
            if left <= 0.0 { break; }
            std::thread::sleep(Duration::from_secs_f64(left.min(0.02)));
        }
    }
}

#[test]
fn live_and_stale() {
    let dir = std::env::temp_dir().join(format!("gpu-coord-{}-{}",std::process::id(),unix()));
    assert!(Client::begin("../escape", &dir).is_err());
    let mut client = Client::begin("demo", &dir).unwrap();
    let file = dir.join("state.json");
    fs::write(&file, serde_json::json!({"version":1,"timestamp":unix(),"targets":{"demo":35}}).to_string()).unwrap();
    assert_eq!(client.budget(),35);
    client.report(160.0).unwrap();
    assert!(dir.join("rate-demo").exists());
    let start = Instant::now();
    client.rest(Duration::from_millis(8),|| false);
    assert!(start.elapsed().as_millis() >= 12);
    fs::write(&file, serde_json::json!({"version":1,"timestamp":unix()-3.0,"targets":{"demo":35}}).to_string()).unwrap();
    std::thread::sleep(Duration::from_millis(60));
    assert_eq!(client.budget(),100);
    drop(client);
    fs::remove_dir_all(dir).unwrap();
}
