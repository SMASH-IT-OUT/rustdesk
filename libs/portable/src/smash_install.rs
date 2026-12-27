//! SMASH-IT-OUT fork: run once from anywhere and it installs itself
//! (owner, 26 Dec 2026, BuildBot docs/app-install-update.md rule 1; BUILDRULE rules/19).
//!
//! The downloaded `rustdesk-V1.<n>.exe` copies itself to
//! `%LOCALAPPDATA%\Programs\RustDesk Smash\rustdesk.exe` (no admin rights, no wizard),
//! adds a Start menu and a desktop shortcut, starts the installed copy and closes.
//! Running a download again is harmless: the same or an older build just starts the
//! installed copy, a newer one replaces it (the old one kept as `.old`, removed by
//! the next start). Settings stay where RustDesk keeps them (`%APPDATA%\RustDesk`).
//! `--portable-here` (or the env `SMASH_NO_INSTALL=1`) runs the download where it is.

use std::path::{Path, PathBuf};

pub const INSTALL_DIR_NAME: &str = "RustDesk Smash";
pub const INSTALLED_EXE: &str = "rustdesk.exe";
#[cfg(windows)]
const BUILD_FILE: &str = "build.txt";
pub const NO_INSTALL_ARG: &str = "--portable-here";

/// This build's number (`<n>` of `V1.<n>`), baked in by smash\build.ps1; 0 = a build
/// BuildBot did not make.
pub fn this_build() -> u32 {
    option_env!("SMASH_BUILD_NUMBER")
        .and_then(|b| b.trim().parse().ok())
        .unwrap_or(0)
}

#[derive(Debug, PartialEq)]
pub enum Plan {
    /// Already running the installed copy: carry on here.
    RunHere,
    /// Copy this EXE into the install folder (replacing an older one), then start it.
    InstallThenStart,
    /// The installed copy is the same build or newer: just start it.
    StartInstalled,
}

pub fn plan(running_from_install_dir: bool, installed_exists: bool, installed_build: u32, mine: u32) -> Plan {
    if running_from_install_dir {
        Plan::RunHere
    } else if !installed_exists || mine > installed_build {
        Plan::InstallThenStart
    } else {
        Plan::StartInstalled
    }
}

pub fn same_dir(a: &Path, b: &Path) -> bool {
    let norm = |p: &Path| {
        let s = p.to_string_lossy().replace('/', "\\");
        s.trim_end_matches('\\').to_lowercase()
    };
    norm(a) == norm(b)
}

#[cfg(windows)]
fn install_dir() -> Option<PathBuf> {
    dirs::data_local_dir().map(|d| d.join("Programs").join(INSTALL_DIR_NAME))
}

#[cfg(windows)]
fn read_build(dir: &Path) -> u32 {
    std::fs::read_to_string(dir.join(BUILD_FILE))
        .ok()
        .and_then(|s| s.trim().parse().ok())
        .unwrap_or(0)
}

/// Some(installed exe) when the caller should start it (with the same arguments)
/// and close; None to carry on running this EXE.
#[cfg(windows)]
pub fn self_install(args: &[String]) -> Option<PathBuf> {
    if args.iter().any(|a| a == NO_INSTALL_ARG)
        || std::env::var("SMASH_NO_INSTALL").map_or(false, |v| v == "1")
    {
        return None;
    }
    let me = std::env::current_exe().ok()?;
    let dir = install_dir()?;
    let target = dir.join(INSTALLED_EXE);
    let here = me.parent().map_or(false, |p| same_dir(p, &dir));
    match plan(here, target.is_file(), read_build(&dir), this_build()) {
        Plan::RunHere => {
            // The update and the install keep the replaced EXE as .old; it is not
            // running any more, so remove it now.
            std::fs::remove_file(dir.join(format!("{INSTALLED_EXE}.old"))).ok();
            if this_build() > 0 && read_build(&dir) != this_build() {
                std::fs::write(dir.join(BUILD_FILE), this_build().to_string()).ok();
            }
            ensure_shortcuts(&target);
            None
        }
        Plan::InstallThenStart => match install(&me, &dir, &target) {
            Ok(()) => {
                ensure_shortcuts(&target);
                Some(target)
            }
            Err(e) => {
                // Never leave Smash without an app: run the download as it is.
                eprintln!("Self-install failed, running from here: {e}");
                None
            }
        },
        Plan::StartInstalled => {
            ensure_shortcuts(&target);
            Some(target)
        }
    }
}

#[cfg(windows)]
fn install(me: &Path, dir: &Path, target: &Path) -> std::io::Result<()> {
    std::fs::create_dir_all(dir)?;
    let tmp = dir.join(format!("{INSTALLED_EXE}.new"));
    std::fs::copy(me, &tmp)?;
    if target.exists() {
        let old = dir.join(format!("{INSTALLED_EXE}.old"));
        std::fs::remove_file(&old).ok();
        // Windows lets a running EXE be renamed, so an older copy that is still
        // open does not block the install.
        std::fs::rename(target, &old)?;
    }
    std::fs::rename(&tmp, target)?;
    std::fs::write(dir.join(BUILD_FILE), this_build().to_string())
}

/// The Start menu and desktop shortcuts, made only when missing.
#[cfg(windows)]
fn ensure_shortcuts(target: &Path) {
    use std::os::windows::process::CommandExt;
    let start_menu = dirs::data_dir()
        .map(|d| d.join("Microsoft\\Windows\\Start Menu\\Programs").join(format!("{INSTALL_DIR_NAME}.lnk")));
    let desktop = dirs::desktop_dir().map(|d| d.join(format!("{INSTALL_DIR_NAME}.lnk")));
    let missing: Vec<PathBuf> = [start_menu, desktop]
        .into_iter()
        .flatten()
        .filter(|p| !p.exists())
        .collect();
    if missing.is_empty() {
        return;
    }
    let q = |p: &Path| p.to_string_lossy().replace('\'', "''");
    let mut script = String::from("$w = New-Object -ComObject WScript.Shell; ");
    for lnk in &missing {
        script += &format!(
            "$s = $w.CreateShortcut('{}'); $s.TargetPath = '{}'; $s.WorkingDirectory = '{}'; $s.Save(); ",
            q(lnk),
            q(target),
            q(target.parent().unwrap_or(target))
        );
    }
    let _ = std::process::Command::new("powershell.exe")
        .args(["-NoProfile", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden", "-Command", &script])
        .creation_flags(0x0800_0000) // CREATE_NO_WINDOW
        .status();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn plans() {
        assert_eq!(plan(true, true, 5, 5), Plan::RunHere);
        assert_eq!(plan(false, false, 0, 5), Plan::InstallThenStart);
        assert_eq!(plan(false, true, 4, 5), Plan::InstallThenStart);
        assert_eq!(plan(false, true, 5, 5), Plan::StartInstalled);
        assert_eq!(plan(false, true, 6, 5), Plan::StartInstalled);
        // A developer build (0) never replaces an installed BuildBot build.
        assert_eq!(plan(false, true, 3, 0), Plan::StartInstalled);
    }

    #[test]
    fn dirs_compare_like_windows() {
        assert!(same_dir(Path::new("C:\\Users\\A\\AppData\\Local\\Programs\\RustDesk Smash\\"),
                         Path::new("c:/users/a/appdata/local/programs/rustdesk smash")));
        assert!(!same_dir(Path::new("C:\\Downloads"), Path::new("C:\\Downloads2")));
    }
}
