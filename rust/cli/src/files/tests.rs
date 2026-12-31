//! Tests for the CLI’s incoming file handling and transfer settings.

use super::*;
use crate::daemon::own_features;
use crate::session::Outgoing as Wire;
use std::sync::atomic::AtomicU64;

const WAIT: Duration = Duration::from_secs(10);
const MIB: usize = 1024 * 1024;
/// A device that shows files_resume_draft1 and not files_large_draft1.
const RESUME: PeerKeys = PeerKeys { resume: true, large: false };

fn temp(tag: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("continoid-cli-files-{tag}-{}", crypto::uuid4()));
    fs::create_dir_all(&dir).unwrap();
    dir
}

/// Bytes that are not all the same, so a misplaced chunk would change the hash.
fn pattern(len: usize) -> Vec<u8> {
    (0..len).map(|i| (i * 31 % 251) as u8).collect()
}

/// Files in a folder (none hidden from this: partials start with a dot).
fn names(dir: &Path) -> Vec<String> {
    let mut v: Vec<String> = fs::read_dir(dir).map(|r| r.filter_map(|e| e.ok()).map(|e| e.file_name().to_string_lossy().into_owned()).collect()).unwrap_or_default();
    v.sort();
    v
}

struct Received {
    inbox: Inbox,
    reports: Arc<Mutex<Vec<Report>>>,
    dir: PathBuf,
}

/// A volume with room to spare, whatever the host's disks look like: 1 TiB free of 2 TiB.
fn plenty() -> SpaceProbe {
    Arc::new(|_: &Path| Some((1 << 40, 2 << 40)))
}

/// A volume of `total` bytes whose free space the test sets.
fn volume(free: &Arc<AtomicU64>, total: u64) -> SpaceProbe {
    let free = free.clone();
    Arc::new(move |_: &Path| Some((free.load(Ordering::Relaxed), total)))
}

fn inbox(resume: bool) -> Received {
    inbox_on(resume, plenty(), MinFree::Default)
}

fn inbox_on(resume: bool, space: SpaceProbe, min_free: MinFree) -> Received {
    let dir = temp("inbox");
    let (tx, mut rx) = mpsc::unbounded_channel();
    let inbox = Inbox::new(InboxConfig { dir: dir.join("in"), receive: true, resume, records: Some(dir.join("file-resume.json")), min_free, space }, tx);
    let reports: Arc<Mutex<Vec<Report>>> = Arc::default();
    let r = reports.clone();
    tokio::spawn(async move {
        while let Some(x) = rx.recv().await {
            r.lock().unwrap().push(x);
        }
    });
    Received { inbox, reports, dir }
}

impl Drop for Received {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.dir);
    }
}

impl Received {
    fn files(&self) -> PathBuf {
        self.dir.join("in")
    }

    async fn wait<T>(&self, what: &str, f: impl Fn(&Report) -> Option<T>) -> T {
        let deadline = std::time::Instant::now() + WAIT;
        loop {
            if let Some(found) = self.reports.lock().unwrap().iter().find_map(&f) {
                return found;
            }
            assert!(std::time::Instant::now() < deadline, "{what}: not seen; reports: {:#?}", self.reports.lock().unwrap());
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
    }

}

#[test]
fn the_map_shows_fast_frames_and_resume_and_plans_follow_the_peer() {
    let map = own_features(false, Switches::default(), false);
    let f = map["features"].as_object().unwrap();
    assert_eq!(f.get(fast::FEATURE), Some(&Value::Bool(true)), "files_fast_draft1 is a capability: always advertised");
    assert_eq!(f.get(resume::FEATURE), Some(&Value::Bool(true)));
    let off = own_features(false, Switches { fast: false, resume: false }, false);
    assert_eq!(off["features"][fast::FEATURE], Value::Bool(false));
    assert_eq!(off["features"][resume::FEATURE], Value::Bool(false));
    // The newest map the agent vectors pin (protocol/test-vectors/agent-v1.json, agentFeatures; older cases are maps
    // earlier installs send).
    let vectors: Value = serde_json::from_str(&fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../../protocol/test-vectors/agent-v1.json")).unwrap()).unwrap();
    let newest = vectors["agentFeatures"].as_array().unwrap().last().unwrap();
    assert_eq!(newest["plaintext"], map, "the newest agentFeatures case in agent-v1.json is what this command advertises");
    assert_eq!(newest["expect"], map["features"]);

    let big = 8 * MIB as u64;
    let both: Map<String, Value> = [(fast::FEATURE, true), (resume::FEATURE, true)].into_iter().map(|(k, v)| (k.to_string(), Value::Bool(v))).collect();
    assert_eq!(Plan::new(&both, big, Switches::default()), Plan { fast: true, resumable: true });
    assert_eq!(Plan::new(&both, big, Switches::default()).chunk(), fast::CHUNK);
    // A peer without the keys (an older app, upstream Continoid) gets JSON chunks and an ordinary offer.
    let none = Map::new();
    let legacy = Plan::new(&none, big, Switches::default());
    assert_eq!(legacy, Plan { fast: false, resumable: false });
    assert_eq!(legacy.chunk(), transfer::FILE_CHUNK);
    // A key that is not JSON true is not shown.
    let odd: Map<String, Value> = [(fast::FEATURE.to_string(), Value::String("true".into()))].into_iter().collect();
    assert!(!Plan::new(&odd, big, Switches::default()).fast);
    // One block or less is never offered resumable; switches off win.
    assert!(!Plan::new(&both, resume::BLOCK, Switches::default()).resumable);
    assert_eq!(Plan::new(&both, big, Switches { fast: false, resume: false }), Plan { fast: false, resumable: false });
}

fn offer_message(id: &str) -> Message {
    let mut m = Message::new("files.offer", "s");
    m.transfer_id = Some(id.into());
    m
}

fn offer_plain(id: &str, data: &[u8], resumable: bool) -> Vec<u8> {
    let sha = ring::digest::digest(&ring::digest::SHA256, data);
    json!({"transferId": id, "name": "doc.pdf", "mimeType": "application/pdf", "size": data.len(), "sha256": crypto::b64(sha.as_ref()), "resumable": resumable}).to_string().into_bytes()
}

/// What the inbox sent: outer kinds (files.accept, files.cancel, ...) and encrypted ones (files.resume).
fn sent(rx: &mut mpsc::UnboundedReceiver<Wire>) -> Vec<String> {
    let mut out = Vec::new();
    while let Ok(w) = rx.try_recv() {
        match w {
            Wire::Plain(m) => out.push(m.kind.clone()),
            Wire::Encrypted { kind, .. } => out.push(kind),
            _ => {}
        }
    }
    out
}

async fn settle(rx: &mut mpsc::UnboundedReceiver<Wire>, want: &str) -> Vec<String> {
    let deadline = std::time::Instant::now() + WAIT;
    let mut all = Vec::new();
    loop {
        all.extend(sent(rx));
        if all.iter().any(|k| k == want) {
            return all;
        }
        assert!(std::time::Instant::now() < deadline, "{want} never sent: {all:?}");
        tokio::time::sleep(Duration::from_millis(5)).await;
    }
}

const PEER: &str = "7e57d00d-0000-4000-8000-0000000000aa";

/// New partials: a dangling link (or anything) at the partial's name is never opened or followed.
#[test]
fn a_new_partial_never_follows_a_link() {
    let dir = temp("create");
    let victim = dir.join("victim");
    let part = transfer::part_path(&dir, &crypto::uuid4());
    std::os::unix::fs::symlink(&victim, &part).unwrap();
    assert!(create_partial(&part).is_err(), "O_EXCL | O_NOFOLLOW: a dangling link is a taken name");
    assert!(!victim.exists(), "the link's target was never created");
    let fresh = transfer::part_path(&dir, &crypto::uuid4());
    let f = create_partial(&fresh).unwrap();
    use std::os::unix::fs::PermissionsExt;
    assert_eq!(f.metadata().unwrap().permissions().mode() & 0o777, 0o600);
    fs::remove_dir_all(&dir).unwrap();
}

/// Publishing checks the partial's name still names the file written: a link or another file swapped in is never
/// moved into the inbox, and the file it points at is untouched.
#[test]
fn a_swapped_partial_is_never_published() {
    let dir = temp("publish");
    let victim = dir.join("victim");
    fs::write(&victim, b"keep me").unwrap();
    for swap in ["link", "file"] {
        let part = transfer::part_path(&dir, &crypto::uuid4());
        let mut f = create_partial(&part).unwrap();
        f.write_all(b"received bytes").unwrap();
        fs::remove_file(&part).unwrap();
        if swap == "link" {
            std::os::unix::fs::symlink(&victim, &part).unwrap();
        } else {
            fs::write(&part, b"something else").unwrap();
        }
        assert!(publish(&f, &part, &dir, "doc.pdf").is_err(), "{swap} in the partial's place");
        assert!(!dir.join("doc.pdf").exists(), "{swap}: nothing published");
        let _ = fs::remove_file(&part);
    }
    assert_eq!(fs::read(&victim).unwrap(), b"keep me");
    // The file written, still at its name, is published.
    let part = transfer::part_path(&dir, &crypto::uuid4());
    let mut f = create_partial(&part).unwrap();
    f.write_all(b"received bytes").unwrap();
    let saved = publish(&f, &part, &dir, "doc.pdf").unwrap();
    assert_eq!(fs::read(saved).unwrap(), b"received bytes");
    assert!(!part.exists());
    fs::remove_dir_all(&dir).unwrap();
}

/// A kept partial is opened without following a link and only as a plain file of this user with one name; one that
/// was swapped for a link or given a second name is dropped (the link, never its target) and the file comes from byte
/// zero. One whose bytes changed fails the re-read through the transfer's own handle and starts again too. One that
/// checks out is proposed with `files.resume`.
#[tokio::test(flavor = "multi_thread")]
async fn kept_partials_are_checked_before_a_resume() {
    let data = pattern(3 * MIB);
    let verified = 2 * MIB;
    for case in ["link", "second name", "changed", "intact"] {
        let r = inbox(true);
        let victim = r.dir.join("victim");
        fs::write(&victim, pattern(verified)).unwrap();
        // An attempt that kept two verified blocks.
        let (h, mut rx) = Handle::for_tests(7);
        let first = crypto::uuid4();
        r.inbox.offer(&h, 7, PEER, RESUME, &offer_message(&first), Some(&offer_plain(&first, &data, true)));
        assert_eq!(sent(&mut rx), vec!["files.accept"]);
        for (seq, block) in data[..verified].chunks(fast::CHUNK).enumerate() {
            r.inbox.chunk(7, PEER, &first, Some(seq as u64), block, fast::MAX_PLAINTEXT);
        }
        r.inbox.closed(7, "closed_by_peer");
        let kept = r.inbox.kept();
        assert_eq!((kept.len(), kept[0].length), (1, verified as u64), "{case}");
        let part = kept[0].part_path();
        match case {
            "link" => {
                fs::remove_file(&part).unwrap();
                std::os::unix::fs::symlink(&victim, &part).unwrap();
            }
            "second name" => fs::hard_link(&part, r.dir.join("other name")).map(|_| ()).unwrap(),
            "changed" => {
                let mut f = fs::OpenOptions::new().write(true).open(&part).unwrap();
                f.write_all(b"not what was received").unwrap();
            }
            _ => {}
        }
        // The next attempt, on a new session.
        let (h, mut rx) = Handle::for_tests(8);
        let second = crypto::uuid4();
        r.inbox.offer(&h, 8, PEER, RESUME, &offer_message(&second), Some(&offer_plain(&second, &data, true)));
        let answers = match case {
            "intact" => settle(&mut rx, "files.resume").await,
            _ => settle(&mut rx, "files.accept").await,
        };
        assert!(!answers.iter().any(|k| k == "files.cancel"), "{case}: {answers:?}");
        if case == "intact" {
            assert!(!answers.iter().any(|k| k == "files.accept"), "{case}: {answers:?}");
        } else {
            assert!(!answers.iter().any(|k| k == "files.resume"), "{case}: never resumed: {answers:?}");
        }
        assert_eq!(fs::read(&victim).unwrap(), pattern(verified), "{case}: the link's target is untouched");
        if case == "link" {
            assert!(fs::symlink_metadata(&part).is_err() || !fs::symlink_metadata(&part).unwrap().file_type().is_symlink(), "the link went");
        }
        if case == "second name" {
            assert_eq!(fs::read(r.dir.join("other name")).unwrap().len(), verified, "the other name keeps its bytes");
        }
        r.inbox.closed(8, "forgotten");
        let _ = fs::remove_dir_all(&r.dir);
    }
}

/// The inbox refuses files while `inbox.receive` is off, offers that break the rules, and chunks out of order or
/// from another session; a forgotten device takes its kept partials with it.
#[tokio::test(flavor = "multi_thread")]
async fn the_inbox_keeps_to_its_rules() {
    let dir = temp("rules");
    let (tx, _rx) = mpsc::unbounded_channel();
    let off = Inbox::new(InboxConfig { dir: dir.join("in"), receive: false, resume: true, records: None, min_free: MinFree::Default, space: plenty() }, tx);
    let (h, mut out) = Handle::for_tests(1);
    let id = crypto::uuid4();
    off.offer(&h, 1, PEER, RESUME, &offer_message(&id), Some(&offer_plain(&id, b"abc", false)));
    assert_eq!(sent(&mut out), vec!["files.rejected"]);
    assert!(!dir.join("in").exists(), "nothing made while off");
    // The sender is told what to do on a server too, with the code and exit a missing permission has.
    let refused = files_refused("web-2", "web-1");
    assert_eq!((refused.code.as_str(), refused.exit), ("not_granted", 5));
    assert!(refused.message.contains("inbox.receive on"));

    let r = inbox(true);
    let (h, mut out) = Handle::for_tests(1);
    // A transfer ID that is not the outer one, a missing hash, and a folder entry are cancelled.
    let id = crypto::uuid4();
    r.inbox.offer(&h, 1, PEER, RESUME, &offer_message(&crypto::uuid4()), Some(&offer_plain(&id, b"abc", false)));
    let mut no_hash: Value = serde_json::from_slice(&offer_plain(&id, b"abc", false)).unwrap();
    no_hash.as_object_mut().unwrap().remove("sha256");
    r.inbox.offer(&h, 1, PEER, RESUME, &offer_message(&id), Some(no_hash.to_string().as_bytes()));
    let mut folder: Value = serde_json::from_slice(&offer_plain(&id, b"abc", false)).unwrap();
    folder["folderTransferId"] = json!(crypto::uuid4());
    r.inbox.offer(&h, 1, PEER, RESUME, &offer_message(&id), Some(folder.to_string().as_bytes()));
    assert_eq!(sent(&mut out), vec!["files.cancel", "files.cancel", "files.cancel"]);
    // A name with a path in it lands under its last part; a chunk from another session is ignored; a gap cancels.
    let data = pattern(100_000);
    let mut plain: Value = serde_json::from_slice(&offer_plain(&id, &data, false)).unwrap();
    plain["name"] = json!("../../etc/passwd");
    r.inbox.offer(&h, 1, PEER, RESUME, &offer_message(&id), Some(plain.to_string().as_bytes()));
    assert_eq!(sent(&mut out), vec!["files.accept"]);
    r.inbox.chunk(2, PEER, &id, Some(0), &data[..1000], fast::MAX_PLAINTEXT);
    r.inbox.chunk(1, "7e57d00d-0000-4000-8000-0000000000bb", &id, Some(0), &data[..1000], fast::MAX_PLAINTEXT);
    assert!(sent(&mut out).is_empty(), "not from the session or device the file is with");
    r.inbox.chunk(1, PEER, &id, Some(0), &data[..50_000], fast::MAX_PLAINTEXT);
    assert_eq!(sent(&mut out), vec!["files.chunk.ack"]);
    r.inbox.chunk(1, PEER, &id, Some(0), &data[50_000..], transfer::MAX_CHUNK_IN);
    assert_eq!(sent(&mut out), vec!["files.cancel"], "a repeated sequence, and a JSON chunk over 48 KiB, cancel");
    assert_eq!(names(&r.files()), Vec::<String>::new());
    // A good one: saved as passwd, the whole file's hash checked.
    let id = crypto::uuid4();
    let mut plain: Value = serde_json::from_slice(&offer_plain(&id, &data, false)).unwrap();
    plain["name"] = json!("../../etc/passwd");
    r.inbox.offer(&h, 1, PEER, RESUME, &offer_message(&id), Some(plain.to_string().as_bytes()));
    r.inbox.chunk(1, PEER, &id, Some(0), &data, fast::MAX_PLAINTEXT);
    let sha = ring::digest::digest(&ring::digest::SHA256, &data);
    r.inbox.complete(1, PEER, Some(json!({"transferId": id, "sha256": crypto::b64(sha.as_ref())}).to_string().as_bytes()));
    r.inbox.quiet();
    assert_eq!(sent(&mut out), vec!["files.accept", "files.chunk.ack", "files.complete.ack"]);
    assert_eq!(names(&r.files()), vec!["passwd".to_string()]);
    // A file whose bytes do not match the offer is not saved.
    let id = crypto::uuid4();
    r.inbox.offer(&h, 1, PEER, RESUME, &offer_message(&id), Some(&offer_plain(&id, &data, false)));
    let mut wrong = data.clone();
    wrong[7] ^= 1;
    r.inbox.chunk(1, PEER, &id, Some(0), &wrong, fast::MAX_PLAINTEXT);
    r.inbox.complete(1, PEER, Some(json!({"transferId": id, "sha256": crypto::b64(sha.as_ref())}).to_string().as_bytes()));
    r.inbox.quiet();
    assert_eq!(sent(&mut out), vec!["files.accept", "files.chunk.ack", "files.cancel"]);
    assert_eq!(names(&r.files()), vec!["passwd".to_string()]);
    // Forgetting the device deletes what it left for a later attempt.
    let big = pattern(2 * MIB);
    let id = crypto::uuid4();
    r.inbox.offer(&h, 1, PEER, RESUME, &offer_message(&id), Some(&offer_plain(&id, &big, true)));
    r.inbox.chunk(1, PEER, &id, Some(0), &big[..MIB], fast::MAX_PLAINTEXT);
    r.inbox.chunk(1, PEER, &id, Some(1), &big[MIB..MIB + 10], fast::MAX_PLAINTEXT);
    r.inbox.closed(1, "closed_by_peer");
    assert_eq!(r.inbox.kept().len(), 1);
    assert_eq!(names(&r.files()).iter().filter(|n| n.ends_with(".part")).count(), 1);
    r.inbox.forget(PEER);
    assert!(r.inbox.kept().is_empty());
    assert_eq!(names(&r.files()), vec!["passwd".to_string()]);
    let _ = fs::remove_dir_all(&r.dir);
    let _ = fs::remove_dir_all(&dir);
}

/// files_large_draft1 (docs/protocol.md "Large files"): the inbox takes a single file over 10 GiB only from a device
/// that shows the key, and never over 256 GiB. No file that size is needed: the offer says 18 GiB.
#[tokio::test(flavor = "multi_thread")]
async fn files_over_10_gib_need_the_large_files_key() {
    let r = inbox(true);
    let (h, mut out) = Handle::for_tests(1);
    let sha = crypto::b64(ring::digest::digest(&ring::digest::SHA256, b"x").as_ref());
    let offer = |id: &str, size: u64| json!({"transferId": id, "name": "film.mkv", "mimeType": "video/x-matroska", "size": size, "sha256": sha}).to_string();
    let film = 18 * GIB;
    let id = crypto::uuid4();
    r.inbox.offer(&h, 1, PEER, RESUME, &offer_message(&id), Some(offer(&id, film).as_bytes()));
    assert_eq!(sent(&mut out), vec!["files.cancel"], "over 10 GiB from a device without the key");
    let large = PeerKeys { resume: true, large: true };
    let id = crypto::uuid4();
    r.inbox.offer(&h, 1, PEER, large, &offer_message(&id), Some(offer(&id, 10 * GIB).as_bytes()));
    let id = crypto::uuid4();
    r.inbox.offer(&h, 1, PEER, RESUME, &offer_message(&id), Some(offer(&id, 10 * GIB).as_bytes()));
    let id = crypto::uuid4();
    r.inbox.offer(&h, 1, PEER, large, &offer_message(&id), Some(offer(&id, film).as_bytes()));
    assert_eq!(sent(&mut out), vec!["files.accept", "files.accept", "files.accept"], "10 GiB from anyone, 18 GiB with the key");
    let id = crypto::uuid4();
    r.inbox.offer(&h, 1, PEER, large, &offer_message(&id), Some(offer(&id, 256 * GIB + 1).as_bytes()));
    assert_eq!(sent(&mut out), vec!["files.cancel"], "over 256 GiB from anyone");
    r.inbox.closed(1, "closed_by_peer");
    assert_eq!(names(&r.files()), Vec::<String>::new(), "nothing kept of files that never started");
    let _ = fs::remove_dir_all(&r.dir);
}

/// `continoid send` checks every file against the device's limit before it reads any, and says the limit plainly; a
/// file whose length moves while it is hashed is not offered.
#[test]
fn send_says_when_a_file_is_too_large_or_changed() {
    let without = Map::new();
    let with: Map<String, Value> = [(transfer::LARGE_FEATURE.to_string(), Value::Bool(true))].into_iter().collect();
    let odd: Map<String, Value> = [(transfer::LARGE_FEATURE.to_string(), Value::String("true".into()))].into_iter().collect();
    assert_eq!(send_limit(&without), 10 * GIB);
    assert_eq!(send_limit(&odd), 10 * GIB, "true only for JSON true");
    assert_eq!(send_limit(&with), 256 * GIB);
    let e = too_large("/films/film.mkv", send_limit(&without));
    assert_eq!(e.message, "/films/film.mkv: Too large: Continoid sends files up to 10 GB");
    assert_eq!((e.code.as_str(), e.exit), ("too_large", 2));
    assert_eq!(too_large("/x", send_limit(&with)).message, "/x: Too large: Continoid sends files up to 256 GB");
    let e = changed("/films/film.mkv");
    assert_eq!(e.message, "/films/film.mkv: The file changed while Continoid was reading it. Try again when it has finished.");
    assert_eq!(e.exit, 1);
}

/// Kept partials survive a restart through their records, and a start sweeps records whose partial is gone.
#[tokio::test(flavor = "multi_thread")]
async fn records_survive_a_restart() {
    let r = inbox(true);
    let big = pattern(3 * MIB);
    let (h, _out) = Handle::for_tests(1);
    let id = crypto::uuid4();
    r.inbox.offer(&h, 1, PEER, RESUME, &offer_message(&id), Some(&offer_plain(&id, &big, true)));
    r.inbox.chunk(1, PEER, &id, Some(0), &big[..MIB], fast::MAX_PLAINTEXT);
    r.inbox.chunk(1, PEER, &id, Some(1), &big[MIB..2 * MIB], fast::MAX_PLAINTEXT);
    r.inbox.chunk(1, PEER, &id, Some(2), &big[2 * MIB..2 * MIB + 1], fast::MAX_PLAINTEXT);
    r.inbox.closed(1, "heartbeat_timeout");
    let kept = r.inbox.kept();
    assert_eq!((kept.len(), kept[0].length), (1, 2 * MIB as u64), "two whole blocks verified");
    let config = InboxConfig { dir: r.files(), receive: true, resume: true, records: Some(r.dir.join("file-resume.json")), min_free: MinFree::Default, space: plenty() };
    let (tx, _rx) = mpsc::unbounded_channel();
    assert_eq!(Inbox::new(config.clone(), tx.clone()).kept(), kept, "read back at start");
    fs::remove_file(kept[0].part_path()).unwrap();
    assert!(Inbox::new(config, tx).kept().is_empty(), "a record without its partial is swept");
    let _ = fs::remove_dir_all(&r.dir);
}

// endregion

/// An offer that names a batch between machines never lands in the inbox: without that batch it is refused, whether the
/// inbox is on or not. A null `machine` is no batch, as for the other optional fields.
#[tokio::test(flavor = "multi_thread")]
async fn an_offer_for_an_unknown_batch_is_refused() {
    let r = inbox(true);
    let (h, mut rx) = Handle::for_tests(1);
    let peer = crypto::uuid4();
    let offer = |machine: Value| {
        let id = crypto::uuid4();
        let mut o: Value = serde_json::from_slice(&offer_plain(&id, b"abc", false)).unwrap();
        o["machine"] = machine;
        r.inbox.offer(&h, 1, &peer, RESUME, &offer_message(&id), Some(o.to_string().as_bytes()));
    };
    offer(json!({"batch": crypto::uuid4(), "i": 0}));
    r.inbox.quiet();
    let refused = rx.try_recv().ok();
    assert!(matches!(&refused, Some(Wire::Encrypted { kind, plaintext, .. }) if kind == "files.cancel" && String::from_utf8_lossy(plaintext).contains("unknown_batch")));
    assert_eq!(names(&r.files()), Vec::<String>::new());
    offer(Value::Null);
    assert!(matches!(rx.try_recv(), Ok(Wire::Plain(m)) if m.kind == "files.accept"));
}

/// A folder of a batch that does not answer holds up its own file and nothing else: the call that brings the offer
/// returns at once, and other files go on. An offer cancelled meanwhile leaves nothing behind.
#[tokio::test(flavor = "multi_thread")]
async fn a_folder_that_hangs_stops_only_its_own_file() {
    struct Hanging(Mutex<std::sync::mpsc::Receiver<()>>, PathBuf, Arc<Mutex<Vec<String>>>);
    struct There(PathBuf, Arc<Mutex<Vec<String>>>);
    impl Batches for Hanging {
        fn place(&self, _: &str, _: &Value, _: u64) -> Result<Box<dyn Place>, &'static str> {
            let _ = self.0.lock().unwrap().recv();
            Ok(Box::new(There(self.1.clone(), self.2.clone())))
        }
        fn reply(&self, _: &str, _: &Message, _: Option<&[u8]>) -> bool {
            false
        }
        fn closed(&self, _: u64) {}
        fn forgotten(&self, _: &str) {}
    }
    impl Place for There {
        fn batch(&self) -> &str {
            "b"
        }
        fn folder(&self) -> PathBuf {
            self.0.clone()
        }
        fn label(&self) -> String {
            "x".into()
        }
        fn create(&self, part: &str) -> io::Result<File> {
            create_partial(&self.0.join(part))
        }
        fn reopen(&self, _: &str) -> io::Result<File> {
            Err(io::ErrorKind::NotFound.into())
        }
        fn holds(&self, _: &str, _: &File) -> bool {
            true
        }
        fn remove(&self, part: &str) {
            fs::remove_file(self.0.join(part)).unwrap();
        }
        fn save(&self, _: File, _: &str) -> Result<(), &'static str> {
            Ok(())
        }
        fn progress(&self, _: u64) {}
        fn failed(&self, why: &str) {
            self.1.lock().unwrap().push(why.into());
        }
    }
    let r = inbox(true);
    let (go, wait) = std::sync::mpsc::channel();
    let ended: Arc<Mutex<Vec<String>>> = Arc::default();
    let folder = r.dir.join("batch");
    fs::create_dir_all(&folder).unwrap();
    let batches: Arc<dyn Batches> = Arc::new(Hanging(Mutex::new(wait), folder.clone(), ended.clone()));
    r.inbox.set_batches(Arc::downgrade(&batches));
    let (h, mut out) = Handle::for_tests(1);
    let stuck = crypto::uuid4();
    let mut o: Value = serde_json::from_slice(&offer_plain(&stuck, b"abc", false)).unwrap();
    o["machine"] = json!({"batch": "b", "i": 0});
    r.inbox.offer(&h, 1, PEER, RESUME, &offer_message(&stuck), Some(o.to_string().as_bytes()));
    // A phone's file from start to end, while the other one hangs.
    let id = crypto::uuid4();
    r.inbox.offer(&h, 1, PEER, RESUME, &offer_message(&id), Some(&offer_plain(&id, b"abc", false)));
    r.inbox.chunk(1, PEER, &id, Some(0), b"abc", fast::MAX_PLAINTEXT);
    let sha = ring::digest::digest(&ring::digest::SHA256, b"abc");
    r.inbox.complete(1, PEER, Some(json!({"transferId": id, "sha256": crypto::b64(sha.as_ref())}).to_string().as_bytes()));
    settle(&mut out, "files.complete.ack").await;
    assert_eq!(names(&r.files()), ["doc.pdf"]);
    assert!(r.inbox.cancel(1, PEER, &stuck));
    go.send(()).unwrap();
    r.inbox.quiet();
    assert_eq!((names(&folder), ended.lock().unwrap().as_slice()), (Vec::<String>::new(), ["cancelled_remote".to_string()].as_slice()));
    assert!(sent(&mut out).is_empty(), "never accepted");
}

// region Free space on a server (inbox.min_free)

const GIB: u64 = 1024 * 1024 * 1024;

#[test]
fn the_floor_is_two_gib_or_five_percent_unless_set() {
    assert_eq!(MinFree::Default.floor(10 * GIB), 2 * GIB, "a small volume keeps 2 GiB");
    assert_eq!(MinFree::Default.floor(100 * GIB), 5 * GIB, "a large one keeps 5%");
    assert_eq!(MinFree::Percent(10.0).floor(100 * GIB), 10 * GIB);
    assert_eq!(MinFree::Bytes(GIB).floor(100 * GIB), GIB);
    assert_eq!(MinFree::Bytes(0).floor(100 * GIB), transfer::FREE_SPACE_MARGIN, "never under the apps' 64 MiB margin");
    for (raw, want) in [("2G", MinFree::Bytes(2 * GIB)), ("500M", MinFree::Bytes(500 << 20)), ("1T", MinFree::Bytes(1 << 40)), ("4096", MinFree::Bytes(4096)),
                        ("2GiB", MinFree::Bytes(2 * GIB)), ("2 GB", MinFree::Bytes(2 * GIB)), ("10%", MinFree::Percent(10.0)), ("0", MinFree::Bytes(0))] {
        assert_eq!(MinFree::parse(raw), Some(want), "{raw}");
    }
    for bad in ["", "lots", "-1G", "2X", "120%", "1.5G"] {
        assert_eq!(MinFree::parse(bad), None, "{bad}");
    }
}

/// An offer that would leave less than the floor free is declined as the apps decline a file they cannot take
/// (`files.cancel`): nothing is created, and the refusal is reported with sizes only.
#[tokio::test(flavor = "multi_thread")]
async fn a_file_that_would_leave_too_little_free_is_refused() {
    let free = Arc::new(AtomicU64::new(3 * GIB));
    let r = inbox_on(true, volume(&free, 10 * GIB), MinFree::Default);
    let (h, mut out) = Handle::for_tests(1);
    // 2 MiB fits (3 GiB free, 2 GiB kept).
    let small = pattern(2 * MIB);
    let first = crypto::uuid4();
    r.inbox.offer(&h, 1, PEER, RESUME, &offer_message(&first), Some(&offer_plain(&first, &small, false)));
    assert_eq!(sent(&mut out), vec!["files.accept"]);
    // 1 GiB more would leave about 2 GiB minus the first file's 2 MiB still to come: refused.
    let big = crypto::uuid4();
    let sha = crypto::b64(ring::digest::digest(&ring::digest::SHA256, b"x").as_ref());
    let offer = json!({"transferId": big, "name": "backup.tar", "mimeType": "application/x-tar", "size": GIB, "sha256": sha}).to_string();
    r.inbox.offer(&h, 1, PEER, RESUME, &offer_message(&big), Some(offer.as_bytes()));
    // The sender hears why, or it could only say that the file was cancelled.
    let Ok(Wire::Encrypted { kind, plaintext, transfer_id, .. }) = out.try_recv() else { panic!("no refusal with a reason") };
    assert_eq!((kind.as_str(), transfer_id.as_deref()), ("files.cancel", Some(big.as_str())));
    let detail: Value = serde_json::from_slice(&plaintext).unwrap();
    assert_eq!((detail["transferId"].as_str(), detail["code"].as_str()), (Some(big.as_str()), Some("insufficient_space")));
    let report = r.wait("refused", |x| match x {
        Report::NoSpace { transfer_id, needed, free, floor, during: false, .. } if *transfer_id == big => Some((*needed, *free, *floor)),
        _ => None,
    }).await;
    assert_eq!(report, (GIB + 2 * MIB as u64, 3 * GIB, 2 * GIB), "what was still to come, what was free, the floor");
    assert_eq!(names(&r.files()).len(), 1, "only the first file's partial");
    let line = Report::NoSpace { transfer_id: big.clone(), device: PEER.into(), name: "backup.tar".into(), size: GIB, needed: report.0, free: report.1, floor: report.2, during: false }.log_line("7e57d00d").unwrap();
    assert!(line.contains("refused: insufficient_space") && line.contains(&report.1.to_string()), "{line}");
    assert!(!line.contains("backup"), "no file name in the log: {line}");
    // A lower floor takes it; a volume that does not say takes it too, as the apps do.
    let low = inbox_on(true, volume(&free, 10 * GIB), MinFree::Bytes(512 << 20));
    let (h2, mut out2) = Handle::for_tests(2);
    low.inbox.offer(&h2, 2, PEER, RESUME, &offer_message(&big), Some(offer.as_bytes()));
    assert_eq!(sent(&mut out2), vec!["files.accept"]);
    let unknown = inbox_on(true, Arc::new(|_: &Path| None), MinFree::Default);
    let (h3, mut out3) = Handle::for_tests(3);
    unknown.inbox.offer(&h3, 3, PEER, RESUME, &offer_message(&big), Some(offer.as_bytes()));
    assert_eq!(sent(&mut out3), vec!["files.accept"]);
}

/// While a file comes in, free space is checked again every 4 MiB: when what is still to come would leave less than
/// the floor, the file stops and its partial goes, resumable or not.
#[tokio::test(flavor = "multi_thread")]
async fn a_file_stops_when_free_space_runs_low_while_it_comes_in() {
    let free = Arc::new(AtomicU64::new(3 * GIB));
    let r = inbox_on(true, volume(&free, 10 * GIB), MinFree::Default);
    let (h, mut out) = Handle::for_tests(1);
    let data = pattern(12 * MIB);
    let id = crypto::uuid4();
    r.inbox.offer(&h, 1, PEER, RESUME, &offer_message(&id), Some(&offer_plain(&id, &data, true)));
    assert_eq!(sent(&mut out), vec!["files.accept"]);
    for (seq, block) in data.chunks(MIB).enumerate().take(4) {
        r.inbox.chunk(1, PEER, &id, Some(seq as u64), block, fast::MAX_PLAINTEXT);
    }
    assert_eq!(sent(&mut out), vec!["files.chunk.ack"; 4], "checked at 4 MiB: room enough");
    // Something else fills the volume: 2 GiB and 1 MiB free, with 4 MiB of this file still to come at the next check.
    free.store(2 * GIB + MIB as u64, Ordering::Relaxed);
    for (seq, block) in data.chunks(MIB).enumerate().skip(4).take(4) {
        r.inbox.chunk(1, PEER, &id, Some(seq as u64), block, fast::MAX_PLAINTEXT);
    }
    let answers = sent(&mut out);
    assert_eq!(answers.last().map(String::as_str), Some("files.cancel"), "{answers:?}");
    assert_eq!(answers.iter().filter(|k| *k == "files.chunk.ack").count(), 3, "stopped at the 8 MiB check");
    let (needed, during) = r.wait("stopped", |x| match x {
        Report::NoSpace { needed, during, .. } => Some((*needed, *during)),
        _ => None,
    }).await;
    assert_eq!((needed, during), (4 * MIB as u64, true));
    assert_eq!(names(&r.files()), Vec::<String>::new(), "the partial went");
    assert!(r.inbox.kept().is_empty(), "nothing kept for a later attempt");
    r.inbox.chunk(1, PEER, &id, Some(8), &data[8 * MIB..9 * MIB], fast::MAX_PLAINTEXT);
    assert!(sent(&mut out).is_empty(), "later chunks are dropped");
}

/// A resumed file needs room only for what is left of it; refused, its partial stays for a later attempt.
#[tokio::test(flavor = "multi_thread")]
async fn a_resume_without_room_keeps_its_partial() {
    let free = Arc::new(AtomicU64::new(3 * GIB));
    let r = inbox_on(true, volume(&free, 10 * GIB), MinFree::Default);
    let data = pattern(3 * MIB);
    let (h, _out) = Handle::for_tests(1);
    let first = crypto::uuid4();
    r.inbox.offer(&h, 1, PEER, RESUME, &offer_message(&first), Some(&offer_plain(&first, &data, true)));
    r.inbox.chunk(1, PEER, &first, Some(0), &data[..MIB], fast::MAX_PLAINTEXT);
    r.inbox.chunk(1, PEER, &first, Some(1), &data[MIB..2 * MIB], fast::MAX_PLAINTEXT);
    r.inbox.closed(1, "closed_by_peer");
    assert_eq!(r.inbox.kept().len(), 1);
    // 1 MiB is left to come; with 2 GiB and half a MiB free it does not fit.
    free.store(2 * GIB + MIB as u64 / 2, Ordering::Relaxed);
    let (h, mut out) = Handle::for_tests(2);
    let second = crypto::uuid4();
    r.inbox.offer(&h, 2, PEER, RESUME, &offer_message(&second), Some(&offer_plain(&second, &data, true)));
    assert_eq!(sent(&mut out), vec!["files.cancel"]);
    let needed = r.wait("refused", |x| match x {
        Report::NoSpace { needed, during: false, .. } => Some(*needed),
        _ => None,
    }).await;
    assert_eq!(needed, MIB as u64, "only the rest has to fit");
    let kept = r.inbox.kept();
    assert_eq!(kept.len(), 1, "the partial is kept");
    assert!(kept[0].part_path().exists());
    // With room again, the next attempt resumes it.
    free.store(3 * GIB, Ordering::Relaxed);
    let third = crypto::uuid4();
    r.inbox.offer(&h, 2, PEER, RESUME, &offer_message(&third), Some(&offer_plain(&third, &data, true)));
    assert!(settle(&mut out, "files.resume").await.iter().all(|k| k != "files.cancel"));
}
