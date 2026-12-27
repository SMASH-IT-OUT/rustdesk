//! SMASH-IT-OUT fork: the app updates itself from Smash's private releases repo
//! (owner, 26 Dec 2026, BuildBot docs/app-install-update.md; BUILDRULE rules/19).
//!
//! BuildBot builds every push to `master` as `rustdesk-V1.<n>.exe` and `.apk`, each
//! with a `.sha256` beside it, under the tag `V1.<n>`, in SMASH-IT-OUT/rustdesk-releases.
//! The build bakes in the build number (`SMASH_BUILD_NUMBER`) and a read-only token
//! (`APP_UPDATE_TOKEN`); a token typed in Settings (`smash-update-token`) wins. The
//! token is never logged or shown.
//!
//! At start and every 4 hours the app asks for the newest release. When it is newer,
//! the existing "new version" card shows it (its url is `smash:V1.<n>`). Nothing is
//! installed without a click:
//! - Windows: download the EXE, check its SHA-256, put it in place of the installed
//!   copy in `%LOCALAPPDATA%\Programs\RustDesk Smash` (the old one kept as `.old`,
//!   removed by the new copy), start it and close.
//! - Android: open the APK download in the browser; Android's installer does the rest.
//!   The repo is private, so the link is GitHub's short-lived signed download link.

use hbb_common::{bail, config::LocalConfig, log, ResultType};
use serde_json::Value;
use std::time::Duration;

pub const OPTION_UPDATE_TOKEN: &str = "smash-update-token";
pub const URL_PREFIX: &str = "smash:";
const DEFAULT_REPO: &str = "SMASH-IT-OUT/rustdesk-releases";
const CHECK_EVERY: Duration = Duration::from_secs(4 * 3600);
#[cfg(windows)]
pub const INSTALL_DIR_NAME: &str = "RustDesk Smash";

/// This build's number: the `<n>` of `V1.<n>`; 0 for a build BuildBot did not make
/// (a developer's build never offers updates).
pub fn this_build() -> u32 {
    option_env!("SMASH_BUILD_NUMBER")
        .and_then(|b| b.trim().parse().ok())
        .unwrap_or(0)
}

fn repo() -> &'static str {
    match option_env!("APP_UPDATE_REPO") {
        Some(r) if !r.trim().is_empty() => r.trim(),
        _ => DEFAULT_REPO,
    }
}

fn token() -> Option<String> {
    let typed = LocalConfig::get_option(OPTION_UPDATE_TOKEN);
    pick_token(&typed, option_env!("APP_UPDATE_TOKEN"))
}

/// The typed token wins; either must look like a token (letters, digits, `_`).
pub fn pick_token(typed: &str, baked: Option<&str>) -> Option<String> {
    let ok = |t: &str| !t.is_empty() && t.chars().all(|c| c.is_ascii_alphanumeric() || c == '_');
    let typed = typed.trim();
    if ok(typed) {
        return Some(typed.to_owned());
    }
    baked.map(str::trim).filter(|t| ok(t)).map(str::to_owned)
}

/// `V1.123` -> 123.
pub fn build_of_tag(tag: &str) -> Option<u32> {
    let rest = tag.trim().strip_prefix('V').or_else(|| tag.trim().strip_prefix('v'))?;
    let (major, n) = rest.split_once('.')?;
    if major != "1" {
        return None;
    }
    n.parse().ok()
}

#[derive(Debug, Clone, PartialEq)]
pub struct Release {
    pub tag: String,
    pub build: u32,
    pub file_id: u64,
    pub file_name: String,
    pub sha_id: Option<u64>,
}

/// The release's `rustdesk-<tag>.<ext>` asset (and its `.sha256`), from GitHub's JSON.
pub fn release_from_json(v: &Value, ext: &str) -> Option<Release> {
    let tag = v.get("tag_name")?.as_str()?.to_owned();
    let build = build_of_tag(&tag)?;
    let name = format!("rustdesk-{tag}.{ext}");
    let assets = v.get("assets")?.as_array()?;
    let id_of = |n: &str| {
        assets
            .iter()
            .find(|a| a.get("name").and_then(Value::as_str) == Some(n))
            .and_then(|a| a.get("id"))
            .and_then(Value::as_u64)
    };
    Some(Release {
        build,
        file_id: id_of(&name)?,
        sha_id: id_of(&format!("{name}.sha256")),
        file_name: name,
        tag,
    })
}

/// The SHA-256 in a `.sha256` file (`<hex> *<name>` or bare hex), lower case.
pub fn sha_from_text(text: &str) -> Option<String> {
    let first = text.split_whitespace().next()?;
    if first.len() == 64 && first.chars().all(|c| c.is_ascii_hexdigit()) {
        Some(first.to_ascii_lowercase())
    } else {
        None
    }
}

pub fn newer(r: &Release, current: u32) -> bool {
    current > 0 && r.build > current
}

fn ext() -> &'static str {
    if cfg!(target_os = "android") {
        "apk"
    } else {
        "exe"
    }
}

fn client(follow: bool) -> ResultType<reqwest::blocking::Client> {
    let policy = if follow {
        reqwest::redirect::Policy::limited(5)
    } else {
        reqwest::redirect::Policy::none()
    };
    Ok(reqwest::blocking::Client::builder()
        .use_rustls_tls()
        .redirect(policy)
        .timeout(Duration::from_secs(600))
        .user_agent("rustdesk-smash-updater")
        .build()?)
}

fn api(path: &str, accept: &str, follow: bool) -> ResultType<reqwest::blocking::Response> {
    let Some(token) = token() else {
        bail!("No update token. Paste one in Settings (Update token).");
    };
    let url = format!("https://api.github.com/repos/{}/{}", repo(), path);
    // reqwest drops the Authorization header when a redirect leaves api.github.com,
    // so the token never reaches the download host.
    let resp = client(follow)?
        .get(url)
        .header("Authorization", format!("Bearer {token}"))
        .header("Accept", accept)
        .header("X-GitHub-Api-Version", "2022-11-28")
        .send()?;
    if !(resp.status().is_success() || resp.status().is_redirection()) {
        bail!("The releases repo answered HTTP {}", resp.status().as_u16());
    }
    Ok(resp)
}

/// The newest release, when it is newer than this build.
pub fn check() -> ResultType<Option<Release>> {
    let v: Value = api("releases/latest", "application/vnd.github+json", true)?.json()?;
    let Some(r) = release_from_json(&v, ext()) else {
        bail!("The newest release has no rustdesk {} file", ext());
    };
    Ok(newer(&r, this_build()).then_some(r))
}

fn announce(r: &Release) {
    let url = format!("{URL_PREFIX}{}", r.tag);
    *crate::common::SOFTWARE_UPDATE_URL.lock().unwrap() = url.clone();
    #[cfg(feature = "flutter")]
    {
        let mut m = std::collections::HashMap::new();
        m.insert("name", "check_software_update_finish");
        m.insert("url", url.as_str());
        if let Ok(data) = serde_json::to_string(&m) {
            let _ = crate::flutter::push_global_event(crate::flutter::APP_TYPE_MAIN, data);
        }
    }
}

/// Check now, then every 4 hours, for the life of the process. Started once.
pub fn start_checks() {
    static ONCE: std::sync::Once = std::sync::Once::new();
    if this_build() == 0 {
        return;
    }
    ONCE.call_once(|| {
        std::thread::spawn(|| loop {
            match check() {
                Ok(Some(r)) => announce(&r),
                Ok(None) => {}
                Err(e) => log::info!("Update check: {e}"),
            }
            std::thread::sleep(CHECK_EVERY);
        });
    });
}

#[cfg(windows)]
fn asset_bytes(id: u64) -> ResultType<Vec<u8>> {
    Ok(api(&format!("releases/assets/{id}"), "application/octet-stream", true)?
        .bytes()?
        .to_vec())
}

/// Android: GitHub's short-lived signed link to the APK, for the browser to download.
pub fn apk_link() -> ResultType<String> {
    let Some(r) = check()? else {
        bail!("This is the newest version.");
    };
    let resp = api(
        &format!("releases/assets/{}", r.file_id),
        "application/octet-stream",
        false,
    )?;
    match resp.headers().get("location").and_then(|l| l.to_str().ok()) {
        Some(l) if l.starts_with("https://") => Ok(l.to_owned()),
        _ => bail!("GitHub gave no download link"),
    }
}

/// Windows: download, check, swap in and restart. Returns only on failure.
#[cfg(windows)]
pub fn install_update() -> ResultType<()> {
    use sha2::{Digest, Sha256};
    let Some(r) = check()? else {
        bail!("This is the newest version.");
    };
    let Some(sha_id) = r.sha_id else {
        bail!("The release has no .sha256 file, so the download cannot be checked.");
    };
    let Some(want) = sha_from_text(&String::from_utf8_lossy(&asset_bytes(sha_id)?)) else {
        bail!("The release's .sha256 file is not readable.");
    };
    let bytes = asset_bytes(r.file_id)?;
    let got = hex::encode(Sha256::digest(&bytes));
    if got != want {
        bail!("The download's SHA-256 does not match; nothing was changed.");
    }
    let Some(dir) = std::env::var_os("LOCALAPPDATA")
        .map(|d| std::path::PathBuf::from(d).join("Programs").join(INSTALL_DIR_NAME))
    else {
        bail!("No local app data folder");
    };
    std::fs::create_dir_all(&dir)?;
    let exe = dir.join("rustdesk.exe");
    let new = dir.join("rustdesk.exe.new");
    std::fs::write(&new, &bytes)?;
    // The running app was unpacked by the installed EXE into its own folder. Close
    // every process from that folder, swap the EXE (the old one kept as .old) and
    // start the new one, which unpacks the new version.
    let unpacked = std::env::current_exe()?
        .parent()
        .map(|p| format!("{}\\", p.to_string_lossy().trim_end_matches('\\')))
        .unwrap_or_default();
    let q = |p: &std::path::Path| p.to_string_lossy().replace('\'', "''");
    let script = format!(
        "Start-Sleep -Seconds 2; \
         Get-Process rustdesk -ErrorAction SilentlyContinue | Where-Object {{ $_.Path -and $_.Path.StartsWith('{unpacked}', [StringComparison]::OrdinalIgnoreCase) }} | Stop-Process -Force; \
         Start-Sleep -Seconds 1; \
         if (Test-Path -LiteralPath '{exe}') {{ Move-Item -LiteralPath '{exe}' -Destination '{old}' -Force }}; \
         Move-Item -LiteralPath '{new}' -Destination '{exe}' -Force; \
         Start-Process -FilePath '{exe}'",
        unpacked = unpacked.replace('\'', "''"),
        exe = q(&exe),
        old = q(&dir.join("rustdesk.exe.old")),
        new = q(&new),
    );
    use std::os::windows::process::CommandExt;
    std::process::Command::new("powershell.exe")
        .args(["-NoProfile", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden", "-Command", &script])
        .creation_flags(0x0800_0000 | 0x0000_0008) // CREATE_NO_WINDOW | DETACHED_PROCESS
        .spawn()?;
    log::info!("Updating to {}", r.tag);
    std::process::exit(0);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tags() {
        assert_eq!(build_of_tag("V1.123"), Some(123));
        assert_eq!(build_of_tag("v1.7"), Some(7));
        assert_eq!(build_of_tag("V2.3"), None);
        assert_eq!(build_of_tag("1.4.6"), None);
    }

    #[test]
    fn picks_this_versions_files() {
        let v = serde_json::json!({"tag_name": "V1.9", "assets": [
            {"name": "rustdesk-V1.9.apk", "id": 1},
            {"name": "rustdesk-V1.9.exe", "id": 2},
            {"name": "rustdesk-V1.9.exe.sha256", "id": 3},
            {"name": "rustdesk-V1.8.exe", "id": 4}]});
        let r = release_from_json(&v, "exe").unwrap();
        assert_eq!((r.build, r.file_id, r.sha_id), (9, 2, Some(3)));
        let r = release_from_json(&v, "apk").unwrap();
        assert_eq!((r.file_id, r.sha_id), (1, None));
        assert!(release_from_json(&serde_json::json!({"tag_name": "V1.9", "assets": []}), "exe").is_none());
    }

    #[test]
    fn newer_only_for_buildbot_builds() {
        let r = Release { tag: "V1.9".into(), build: 9, file_id: 1, file_name: String::new(), sha_id: None };
        assert!(newer(&r, 8));
        assert!(!newer(&r, 9));
        assert!(!newer(&r, 0));
    }

    #[test]
    fn sha_file() {
        let h = "A".repeat(64);
        assert_eq!(sha_from_text(&format!("{h} *rustdesk-V1.9.exe\n")), Some("a".repeat(64)));
        assert_eq!(sha_from_text("nope"), None);
    }

    #[test]
    fn typed_token_wins() {
        assert_eq!(pick_token(" ghp_typed ", Some("baked")), Some("ghp_typed".into()));
        assert_eq!(pick_token("", Some("baked_1")), Some("baked_1".into()));
        assert_eq!(pick_token("bad token!", None), None);
        assert_eq!(pick_token("", Some("")), None);
    }
}
