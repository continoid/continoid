// File size limits and safe storage for files received by the macOS CLI.

use std::fs::{self, File};
use std::io;
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::{MetadataExt, OpenOptionsExt};
use std::path::{Path, PathBuf};

/// The JSON transport's chunk: 24 KiB of file bytes before encryption.
pub const FILE_CHUNK: usize = 24 * 1024;
/// The largest file every peer takes (the Mac's limit), and the only limit for clipboard items and folder entries.
pub const MAX_FILE: u64 = 10 * 1024 * 1024 * 1024;
/// The largest single file between two peers that show `files_large_draft1` (docs/protocol.md "Large files").
pub const MAX_FILE_LARGE: u64 = 256 * 1024 * 1024 * 1024;
/// Files over 10 GiB: a capability, advertised whenever this client supports it, used only on a protocol 2 session.
pub const LARGE_FEATURE: &str = "files_large_draft1";
/// The largest single file (no clipboard purpose, not in a folder) with large files on (`large`) or off.
pub fn max_file(large: bool) -> u64 {
    if large {
        MAX_FILE_LARGE
    } else {
        MAX_FILE
    }
}

/// A limit in whole GB, as messages say it: "10" for 10 GiB.
pub fn limit_gb(limit: u64) -> u64 {
    limit / (1024 * 1024 * 1024)
}

/// A received JSON chunk may be larger than this end's own (peers differ), never larger than a frame allows.
pub const MAX_CHUNK_IN: usize = 48 * 1024;
/// A received file's name, in bytes, before any " 2" numbering.
const NAME_MAX: usize = 200;

pub fn safe_name(name: &str) -> String {
    let last = name.rsplit(['/', '\\']).next().unwrap_or("");
    let cleaned: String = last.chars().filter(|c| !crate::session::invisible(*c) && !matches!(c, ':' | '*' | '?' | '"' | '<' | '>' | '|')).collect();
    let trimmed = cleaned.trim().trim_start_matches('.').trim_end_matches(['.', ' ']).trim();
    let mut out = if trimmed.is_empty() || trimmed == ".." { "file".to_string() } else { trimmed.to_string() };
    if out.len() > NAME_MAX {
        let (stem, ext) = split_ext(&out);
        let ext = if ext.len() > 16 { "" } else { ext };
        let mut stem = stem.to_string();
        while stem.len() + ext.len() > NAME_MAX {
            stem.pop();
        }
        out = format!("{stem}{ext}");
    }
    out
}

/// "photo.jpg" -> ("photo", ".jpg"); a leading dot or none -> (name, "").
fn split_ext(name: &str) -> (&str, &str) {
    match name.rfind('.') {
        Some(i) if i > 0 && i < name.len() - 1 => (&name[..i], &name[i..]),
        _ => (name, ""),
    }
}

pub fn numbered(name: &str, n: u32) -> String {
    if n <= 1 {
        return name.to_string();
    }
    let (stem, ext) = split_ext(name);
    format!("{stem} {n}{ext}")
}

/// Moves a verified partial to the first available name without replacing an existing file.
pub fn place(part: &Path, dir: &Path, name: &str) -> io::Result<PathBuf> {
    if !fs::symlink_metadata(part)?.file_type().is_file() {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "the partial is not a plain file"));
    }
    let to_cstr = |path: &Path| std::ffi::CString::new(path.as_os_str().as_bytes())
        .map_err(|error| io::Error::new(io::ErrorKind::InvalidInput, error));
    let source = to_cstr(part)?;
    for n in 1..10_000u32 {
        let target = dir.join(numbered(name, n));
        let destination = to_cstr(&target)?;
        // SAFETY: both paths are NUL-terminated and live throughout the call.
        if unsafe { libc::renamex_np(source.as_ptr(), destination.as_ptr(), libc::RENAME_EXCL) } == 0 {
            return Ok(target);
        }
        let error = io::Error::last_os_error();
        if error.kind() != io::ErrorKind::AlreadyExists {
            return Err(error);
        }
    }
    Err(io::Error::new(io::ErrorKind::AlreadyExists, "no free name"))
}

/// Opens a kept partial to resume it, read and write, without following a link at its name, and only when it is a
/// plain file of this user with no other name: anything with write access to the receive folder could otherwise
/// swap the partial for a link to another file during the hours it waits, and the resume would cut that file and
/// write into it (security review 1.0, F1). Every later read and write goes through this handle, never the path.
pub fn open_partial(path: &Path) -> io::Result<File> {
    let mut options = fs::OpenOptions::new();
    options.read(true).write(true).custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK);
    let file = options.open(path)?;
    let meta = file.metadata()?;
    let refused = |why: &str| Err(io::Error::new(io::ErrorKind::InvalidData, format!("partial refused: {why}")));
    if !meta.file_type().is_file() {
        return refused("not a plain file");
    }
    // SAFETY: geteuid has no preconditions.
    if meta.nlink() != 1 || meta.uid() != unsafe { libc::geteuid() } {
        return refused("another name or owner");
    }
    Ok(file)
}

/// Room kept free on the receiving volume beyond what the files arriving need (the Mac's rule, 0.10 M6).
pub const FREE_SPACE_MARGIN: u64 = 64 * 1024 * 1024;

/// The hidden partial file for a transfer, beside where the file will land.
pub fn part_path(dir: &Path, transfer_id: &str) -> PathBuf {
    dir.join(format!(".continoid-{transfer_id}.part"))
}

/// A MIME type from a file name, for `files.offer` when the host does not know one.
pub fn mime_for(name: &str) -> &'static str {
    let ext = split_ext(name).1.trim_start_matches('.').to_ascii_lowercase();
    match ext.as_str() {
        "txt" | "log" | "md" => "text/plain",
        "json" => "application/json",
        "pdf" => "application/pdf",
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "heic" => "image/heic",
        "gif" => "image/gif",
        "webp" => "image/webp",
        "mp4" => "video/mp4",
        "mov" => "video/quicktime",
        "mp3" => "audio/mpeg",
        "m4a" => "audio/mp4",
        "zip" => "application/zip",
        "gz" | "tgz" => "application/gzip",
        "csv" => "text/csv",
        "html" | "htm" => "text/html",
        _ => "application/octet-stream",
    }
}

/// A link the apps send and show: http or https, a host, no user name or password, no spaces, control characters
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_are_safe() {
        assert_eq!(safe_name("../../etc/passwd"), "passwd");
        assert_eq!(safe_name("C:\\Users\\a\\photo.jpg"), "photo.jpg");
        assert_eq!(safe_name(".hidden"), "hidden");
        assert_eq!(safe_name("  "), "file");
        assert_eq!(safe_name(".."), "file");
        assert_eq!(safe_name("a\u{202E}b.txt"), "ab.txt");
        let long = format!("{}.jpeg", "x".repeat(400));
        let s = safe_name(&long);
        assert!(s.len() <= 200 && s.ends_with(".jpeg"));
    }

    #[test]
    fn a_partial_swapped_for_a_link_is_never_written_through() {
        // Security review 1.0, F1: a link put in place of a kept partial made the resume cut and overwrite its target.
        let dir = std::env::temp_dir().join(format!("continoid-partial-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let victim = dir.join("victim");
        fs::write(&victim, b"keep me").unwrap();
        let part = part_path(&dir, "00000000-0000-4000-8000-000000000000");
        std::os::unix::fs::symlink(&victim, &part).unwrap();
        assert!(open_partial(&part).is_err());
        // A second name for the same file (a hard link) is refused too.
        let hard = dir.join("hard.part");
        fs::hard_link(&victim, &hard).unwrap();
        assert!(open_partial(&hard).is_err());
        // And place() never moves a link into the folder as if it were the received file.
        assert!(place(&part, &dir, "photo.jpg").is_err());
        assert!(!dir.join("photo.jpg").exists());
        assert_eq!(fs::read(&victim).unwrap(), b"keep me");
        // A plain partial of this user opens as before.
        let plain = dir.join("plain.part");
        fs::write(&plain, b"abc").unwrap();
        assert!(open_partial(&plain).is_ok());
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn numbering_follows_finder() {
        assert_eq!(numbered("photo.jpg", 1), "photo.jpg");
        assert_eq!(numbered("photo.jpg", 2), "photo 2.jpg");
        assert_eq!(numbered("README", 3), "README 3");
        assert_eq!(numbered("archive.tar.gz", 2), "archive.tar 2.gz");
    }

    #[test]
    fn placing_never_overwrites() {
        let dir = std::env::temp_dir().join(format!("continoid-place-{}", crate::crypto::uuid4()));
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join("a.txt"), b"old").unwrap();
        let part = part_path(&dir, "t1");
        fs::write(&part, b"new").unwrap();
        let placed = place(&part, &dir, "a.txt").unwrap();
        assert_eq!(placed.file_name().unwrap(), numbered("a.txt", 2).as_str());
        assert_eq!(fs::read(dir.join("a.txt")).unwrap(), b"old");
        assert_eq!(fs::read(&placed).unwrap(), b"new");
        assert!(!part.exists());
        fs::remove_dir_all(&dir).unwrap();
    }

}
