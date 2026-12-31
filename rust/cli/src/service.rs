//! Installs the Continoid CLI as a per-user launchd agent.

use crate::client;
use crate::paths::Paths;
use serde_json::{json, Value};
use std::path::PathBuf;
use std::process::Command;
use std::time::Duration;

pub const LABEL: &str = "com.continoid.app.cli";

fn plist_label(paths: &Paths) -> String {
    if paths.profile == "default" { LABEL.into() } else { format!("{LABEL}.{}", paths.profile) }
}

fn home() -> PathBuf {
    std::env::var_os("HOME").map(PathBuf::from).unwrap_or_default()
}

pub fn unit_path(paths: &Paths) -> PathBuf {
    home().join("Library/LaunchAgents").join(format!("{}.plist", plist_label(paths)))
}

/// This binary, when a service may name it.
pub fn exe() -> Result<PathBuf, String> {
    let exe = std::env::current_exe().and_then(|p| p.canonicalize()).map_err(|e| format!("cannot find this binary: {e}"))?;
    if exe.to_string_lossy().chars().any(|c| c.is_control()) {
        return Err("the binary's path has control characters".into());
    }
    if exe.starts_with("/private/tmp") || exe.to_string_lossy().contains("/target/") {
        return Err(format!("{} looks temporary; install continoid (for example to ~/.local/bin) and run service install from there", exe.display()));
    }
    Ok(exe)
}

fn profile_args(paths: &Paths) -> Vec<String> {
    if paths.profile == "default" { vec![] } else { vec!["--profile".into(), paths.profile.clone()] }
}

/// The folders the commands were told to use. The service must use the same: its settings are in the first, and keyrings
/// that must stay blocked may be in the second.
fn kept_env() -> Vec<(&'static str, String)> {
    ["XDG_CONFIG_HOME", "XDG_DATA_HOME"].into_iter().filter_map(|k| Some((k, std::env::var(k).ok().filter(|v| v.starts_with('/') && !v.chars().any(char::is_control))?))).collect()
}

pub fn launchd_plist(exe: &str, paths: &Paths) -> String {
    launchd_plist_with(exe, paths, &kept_env())
}

fn launchd_plist_with(exe: &str, paths: &Paths, env: &[(&str, String)]) -> String {
    let mut args = vec![exe.to_string()];
    args.extend(profile_args(paths));
    args.push("daemon".into());
    args.push("--service".into());
    let program: String = args.iter().map(|a| format!("    <string>{}</string>\n", xml(a))).collect();
    let log = paths.state.join("daemon.log");
    let env: String = env.iter().map(|(k, v)| format!("    <key>{k}</key>\n    <string>{}</string>\n", xml(v))).collect();
    let env = if env.is_empty() { env } else { format!("  <key>EnvironmentVariables</key>\n  <dict>\n{env}  </dict>\n") };
    format!(
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n\
<plist version=\"1.0\">\n\
<dict>\n\
  <key>Label</key>\n  <string>{label}</string>\n\
  <key>ProgramArguments</key>\n  <array>\n{program}  </array>\n\
{env}  <key>RunAtLoad</key>\n  <true/>\n\
  <key>KeepAlive</key>\n  <true/>\n\
  <key>ProcessType</key>\n  <string>Background</string>\n\
  <key>Umask</key>\n  <integer>63</integer>\n\
  <key>StandardErrorPath</key>\n  <string>{log}</string>\n\
  <key>StandardOutPath</key>\n  <string>{log}</string>\n\
</dict>\n\
</plist>\n",
        label = plist_label(paths),
        log = xml(&log.to_string_lossy()),
    )
}

fn xml(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
}

fn run(cmd: &str, args: &[&str]) -> Result<String, String> {
    let out = Command::new(cmd).args(args).output().map_err(|e| format!("{cmd}: {e}"))?;
    if out.status.success() {
        Ok(String::from_utf8_lossy(&out.stdout).trim().to_string())
    } else {
        Err(format!("{cmd} {}: {}", args.join(" "), String::from_utf8_lossy(&out.stderr).trim()))
    }
}

/// launchd loads a per-user agent in the Mac’s graphical login session.
pub fn can_start() -> bool {
    run("launchctl", &["print", &format!("gui/{}", unsafe { libc::getuid() })]).is_ok()
}

/// The service file is there and names this binary and profile as `install` would write it.
pub fn is_current(paths: &Paths) -> bool {
    let Ok(exe) = exe() else { return false };
    let exe = exe.to_string_lossy();
    let want = launchd_plist(&exe, paths);
    std::fs::read_to_string(unit_path(paths)).is_ok_and(|have| have == want)
}

/// Installs the service, or restarts it when it is there, so it reads the settings as they are now.
pub async fn install_fresh(paths: &Paths) -> Result<Value, String> {
    // A background process a command started holds the profile's lock: ask it to stop first.
    let _ = client::request(paths, "shutdown", json!({}), false, |_| {}).await;
    tokio::time::sleep(Duration::from_millis(600)).await;
    install(paths)
}

pub fn install(paths: &Paths) -> Result<Value, String> {
    let exe = exe()?;
    let exe_s = exe.to_string_lossy().to_string();
    let path = unit_path(paths);
    if let Some(dir) = path.parent() {
        std::fs::create_dir_all(dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    }
    paths.ensure().map_err(|e| e.to_string())?;
    std::fs::write(&path, launchd_plist(&exe_s, paths)).map_err(|e| format!("{}: {e}", path.display()))?;
    let uid = unsafe { libc::getuid() };
    let domain = format!("gui/{uid}");
    let _ = run("launchctl", &["bootout", &format!("{domain}/{}", plist_label(paths))]);
    // bootout returns before the old process is gone, and until then bootstrap fails.
    let mut tries = 0;
    while let Err(e) = run("launchctl", &["bootstrap", &domain, &path.to_string_lossy()]) {
        tries += 1;
        if tries == 5 || !can_start() {
            return Err(e);
        }
        std::thread::sleep(Duration::from_millis(400));
    }
    Ok(json!({"installed": path.to_string_lossy(), "manager": "launchd", "label": plist_label(paths), "binary": exe_s}))
}

pub fn uninstall(paths: &Paths) -> Result<Value, String> {
    let path = unit_path(paths);
    let uid = unsafe { libc::getuid() };
    let _ = run("launchctl", &["bootout", &format!("gui/{uid}/{}", plist_label(paths))]);
    let existed = std::fs::remove_file(&path).is_ok();
    Ok(json!({"removed": existed, "path": path.to_string_lossy()}))
}

pub fn status(paths: &Paths) -> Value {
    let path = unit_path(paths);
    let installed = path.exists();
    let uid = unsafe { libc::getuid() };
    let running = run("launchctl", &["print", &format!("gui/{uid}/{}", plist_label(paths))]).map(|o| o.contains("state = running")).unwrap_or(false);
    json!({"manager": "launchd", "installed": installed, "path": path.to_string_lossy(), "active": running, "enabled": installed})
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unit_files_name_the_profile() {
        let paths = Paths::resolve(Some("ci")).unwrap();
        let plist = launchd_plist("/usr/local/bin/continoid", &paths);
        assert!(plist.contains("<string>com.continoid.app.cli.ci</string>"));
        assert!(plist.contains("<string>--service</string>"));
    }

    /// Setup and the service look in the same folders.
    #[test]
    fn the_service_gets_the_folders_of_the_commands() {
        let paths = Paths::resolve(Some("ci")).unwrap();
        let env = [("XDG_CONFIG_HOME", "/srv/a & $b/100%".to_string()), ("XDG_DATA_HOME", "/srv/data".to_string())];
        let plist = launchd_plist_with("/b", &paths, &env);
        assert!(plist.contains("<key>EnvironmentVariables</key>\n  <dict>\n    <key>XDG_CONFIG_HOME</key>\n    <string>/srv/a &amp; $b/100%</string>\n    <key>XDG_DATA_HOME</key>\n    <string>/srv/data</string>\n  </dict>"), "{plist}");
        assert!(!launchd_plist_with("/b", &paths, &[]).contains("EnvironmentVariables"));
    }
}
