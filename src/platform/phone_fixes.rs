//! SMASH-IT-OUT fork: two fixes for driving a Windows PC from a phone (Smash, 27 Dec 2026).
//!
//! 1. Left-right scrolling per app. The host can flip the horizontal scroll while an
//!    app on a list is in front. The list is the option `reverse-hscroll-apps` (comma
//!    separated exe names, such as `excel.exe`). It is EMPTY by default since 29 Dec
//!    2026: the first version flipped Excel on a guess that was never tested, and the
//!    phone sent no left-right scroll at all then (see flutter/lib/common/touch_scroll.dart),
//!    so the flip could only turn a PC-to-PC scroll in Excel the wrong way round.
//! 2. Phone-friendly screen sizes: a portrait size on a landscape monitor turns the
//!    monitor (Windows display orientation) instead of failing, and a landscape size
//!    turns it back. The original size, and so the original orientation, is put back
//!    when the last phone disconnects (display_service::restore_resolutions).
//!
//! Only pure logic lives here, so `rustc --test` can check it on any PC.

/// The option that lists the apps whose left-right scroll the host flips.
pub const OPTION_REVERSE_HSCROLL_APPS: &str = "reverse-hscroll-apps";
pub const DEFAULT_REVERSE_HSCROLL_APPS: &str = "";

/// The exe names (lower case) whose horizontal scroll is flipped, from the option's value.
pub fn reverse_hscroll_apps(option: &str) -> Vec<String> {
    let option = option.trim();
    let option = if option.is_empty() {
        DEFAULT_REVERSE_HSCROLL_APPS
    } else {
        option
    };
    if option.eq_ignore_ascii_case("none") {
        return vec![];
    }
    option
        .split(|c| c == ',' || c == ';')
        .map(|s| s.trim().to_ascii_lowercase())
        .filter(|s| !s.is_empty())
        .map(|s| if s.ends_with(".exe") { s } else { format!("{s}.exe") })
        .collect()
}

/// True when the app at `exe_path` (full path or bare name) is on the list.
pub fn app_reverses_hscroll(exe_path: &str, apps: &[String]) -> bool {
    let name = exe_path
        .rsplit(|c| c == '\\' || c == '/')
        .next()
        .unwrap_or(exe_path)
        .to_ascii_lowercase();
    apps.iter().any(|a| *a == name)
}

/// Windows display orientations (DMDO_*).
pub const DMDO_DEFAULT: u32 = 0;
pub const DMDO_90: u32 = 1;
pub const DMDO_180: u32 = 2;
pub const DMDO_270: u32 = 3;

/// The orientation to ask Windows for when changing a monitor that now shows
/// `cur_w` x `cur_h` at orientation `cur_orient` to `want_w` x `want_h`.
/// None: keep the orientation (a plain size change).
pub fn orientation_for(cur_w: u32, cur_h: u32, cur_orient: u32, want_w: u32, want_h: u32) -> Option<u32> {
    let turned = cur_orient == DMDO_90 || cur_orient == DMDO_270;
    let now_portrait = cur_h > cur_w;
    // The panel's own shape: what it shows with no turn.
    let panel_portrait = now_portrait != turned;
    let want_portrait = want_h > want_w;
    if want_w == want_h || want_portrait == now_portrait {
        return None;
    }
    if want_portrait == panel_portrait {
        // Back to the panel's own shape. Keep an upside-down screen upside down.
        Some(if cur_orient == DMDO_270 || cur_orient == DMDO_180 {
            DMDO_180
        } else {
            DMDO_DEFAULT
        })
    } else {
        Some(DMDO_90)
    }
}

/// SMASH-IT-OUT fork: the file name (without `.lnk`) of a desktop shortcut that
/// connects straight to one PC ("Create desktop shortcut", `--connect <id>`).
/// Upstream names it by the ID alone; a name a person gave the PC is easier to find.
/// The name goes into a script and a file name, so only plain characters are kept.
pub fn connect_shortcut_name(id: &str, alias: &str, hostname: &str) -> String {
    let clean = |s: &str| -> String {
        let kept: String = s
            .chars()
            .filter(|c| c.is_ascii_alphanumeric() || matches!(c, ' ' | '-' | '_' | '.'))
            .take(40)
            .collect();
        kept.trim().trim_matches('.').trim().to_owned()
    };
    // ':' (an ID with a port) is not allowed in a Windows file name.
    let id = clean(&id.replace(':', "_"));
    let alias = clean(alias);
    let name = if alias.is_empty() { clean(hostname) } else { alias };
    if name.is_empty() || name == id {
        id
    } else {
        format!("{name} ({id})")
    }
}

/// SMASH-IT-OUT fork: the program a connect shortcut starts. The installed copy
/// (`%LOCALAPPDATA%\Programs\RustDesk Smash\rustdesk.exe`, libs/portable smash_install.rs)
/// when it exists, because it unpacks the newest build before it connects; the
/// running program otherwise. `installed_exists` says whether a path is a file.
pub fn connect_shortcut_target(
    local_app_data: Option<&str>,
    current_exe: &str,
    installed_exists: impl Fn(&str) -> bool,
) -> String {
    if let Some(dir) = local_app_data.map(|d| d.trim_end_matches('\\')).filter(|d| !d.is_empty()) {
        let installed = format!("{dir}\\Programs\\RustDesk Smash\\rustdesk.exe");
        // A '"' would end the script's string early; no real path holds one.
        if !installed.contains('"') && installed_exists(&installed) {
            return installed;
        }
    }
    current_exe.to_owned()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn default_list_is_empty_and_none_turns_it_off() {
        assert!(reverse_hscroll_apps("").is_empty());
        assert!(reverse_hscroll_apps("  ").is_empty());
        assert!(reverse_hscroll_apps("none").is_empty());
        assert_eq!(
            reverse_hscroll_apps("EXCEL, winword.exe;; "),
            vec!["excel.exe".to_string(), "winword.exe".to_string()]
        );
    }

    #[test]
    fn matches_exe_name_from_full_path() {
        let apps = reverse_hscroll_apps("excel");
        assert!(app_reverses_hscroll(
            r"C:\Program Files\Microsoft Office\root\Office16\EXCEL.EXE",
            &apps
        ));
        assert!(!app_reverses_hscroll(r"C:\Program Files\Google\Chrome\chrome.exe", &apps));
        assert!(!app_reverses_hscroll(r"C:\x\notexcel.exe", &apps));
        assert!(!app_reverses_hscroll(r"C:\x\EXCEL.EXE", &reverse_hscroll_apps("")));
        assert!(!app_reverses_hscroll(r"C:\x\notexcel.exe", &apps));
    }

    #[test]
    fn portrait_on_landscape_panel_turns_it() {
        assert_eq!(orientation_for(1920, 1080, DMDO_DEFAULT, 1080, 1920), Some(DMDO_90));
        // already portrait (turned): same shape, keep the turn
        assert_eq!(orientation_for(1080, 1920, DMDO_90, 900, 1600), None);
        // landscape again (the restore on disconnect): turn back
        assert_eq!(orientation_for(1080, 1920, DMDO_90, 1920, 1080), Some(DMDO_DEFAULT));
        assert_eq!(orientation_for(1080, 1920, DMDO_270, 1920, 1080), Some(DMDO_180));
        // plain size change and 4:3 keep the orientation
        assert_eq!(orientation_for(1920, 1080, DMDO_DEFAULT, 1024, 768), None);
    }

    #[test]
    fn portrait_panel_is_handled_too() {
        // a portrait panel showing landscape (turned): portrait wish = back to its own shape
        assert_eq!(orientation_for(1920, 1080, DMDO_90, 1080, 1920), Some(DMDO_DEFAULT));
        // a portrait panel unturned, landscape wish = turn it
        assert_eq!(orientation_for(1080, 1920, DMDO_DEFAULT, 1920, 1080), Some(DMDO_90));
    }

    #[test]
    fn connect_shortcut_is_named_by_alias_then_hostname_then_id() {
        assert_eq!(connect_shortcut_name("123456789", "Office PC", "DESKTOP-1"), "Office PC (123456789)");
        assert_eq!(connect_shortcut_name("123456789", " ", "DESKTOP-1"), "DESKTOP-1 (123456789)");
        assert_eq!(connect_shortcut_name("123456789", "", ""), "123456789");
        assert_eq!(connect_shortcut_name("10.0.0.5:21118", "", ""), "10.0.0.5_21118");
        // Nothing that could break out of the script or the file name survives.
        assert_eq!(connect_shortcut_name("1", "a\"b\\c/d:e*f?", ""), "abcdef (1)");
        assert_eq!(connect_shortcut_name("1", "\u{00e9}\u{4e2d}", "pc"), "pc (1)");
    }

    #[test]
    fn connect_shortcut_starts_the_installed_copy_when_there_is_one() {
        let installed = r"C:\Users\a\AppData\Local\Programs\RustDesk Smash\rustdesk.exe";
        let cur = r"C:\Users\a\AppData\Local\rustdesk\rustdesk.exe";
        assert_eq!(
            connect_shortcut_target(Some(r"C:\Users\a\AppData\Local"), cur, |p| p == installed),
            installed
        );
        assert_eq!(connect_shortcut_target(Some(r"C:\Users\a\AppData\Local\\"), cur, |p| p == installed), installed);
        assert_eq!(connect_shortcut_target(Some(r"C:\Users\a\AppData\Local"), cur, |_| false), cur);
        assert_eq!(connect_shortcut_target(None, cur, |_| true), cur);
        assert_eq!(connect_shortcut_target(Some(""), cur, |_| true), cur);
    }
}
