//! Persists incoming batch data before publishing file names.

use std::collections::HashMap;
use std::fs::File;
use std::io;
use std::os::fd::AsRawFd;

/// Files smaller than 1 MiB can wait for a group sync.
pub const SMALL: u64 = 1024 * 1024;
pub const GROUP: usize = 256;
const INDIVIDUAL_SYNC_LIMIT: usize = 4;

/// Syncs group members and returns the indices of files that may not be on disk.
/// fsync submits each file. sync_all on the last file on a volume flushes what
/// was submitted to that volume.
pub fn sync_bytes(volumes: &[u64], open: impl Fn(usize) -> io::Result<File>) -> Vec<usize> {
    if volumes.len() <= INDIVIDUAL_SYNC_LIMIT {
        return (0..volumes.len())
            .filter(|&index| open(index).and_then(|file| file.sync_all()).is_err())
            .collect();
    }

    let mut last_file = HashMap::new();
    let mut failed = Vec::new();
    for (index, &volume) in volumes.iter().enumerate() {
        match open(index) {
            // SAFETY: The descriptor is open for the lifetime of file.
            Ok(file) if unsafe { libc::fsync(file.as_raw_fd()) } == 0 => {
                last_file.insert(volume, file);
            }
            _ => failed.push(index),
        }
    }
    for (volume, file) in last_file {
        if file.sync_all().is_err() {
            failed.extend((0..volumes.len()).filter(|&index| volumes[index] == volume));
        }
    }
    failed.sort_unstable();
    failed.dedup();
    failed
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::MetadataExt;

    /// A group is on the disk after one call, and a file that is gone is named and not lost among the others.
    #[test]
    fn a_group_says_which_file_did_not_make_it() {
        let dir = std::env::temp_dir().join(format!("continoid-cli-disk-{}", crate::crypto::uuid4()));
        std::fs::create_dir_all(&dir).unwrap();
        let volumes: Vec<u64> = (0..9)
            .map(|n| {
                let f = File::create(dir.join(n.to_string())).unwrap();
                f.metadata().unwrap().dev()
            })
            .collect();
        let open = |n: usize| File::open(dir.join(n.to_string()));
        for n in [2, 9] {
            assert_eq!(sync_bytes(&volumes[..n], open), Vec::<usize>::new());
        }
        std::fs::remove_file(dir.join("1")).unwrap();
        assert_eq!(sync_bytes(&volumes[..2], open), [1]);
        assert_eq!(sync_bytes(&volumes, open), [1]);
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
