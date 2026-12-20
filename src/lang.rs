use hbb_common::regex::Regex;
use std::ops::Deref;

mod cn;
mod en;
mod tw;

pub const LANGS: &[(&str, &str)] = &[
    ("en", "English"),
    ("zh-cn", "简体中文"),
    ("zh-tw", "繁體中文"),
];

pub(crate) fn cjk_ui_unavailable() -> bool {
    cfg!(all(
        target_os = "linux",
        target_arch = "aarch64",
        feature = "flutter"
    ))
}

pub(crate) fn is_cjk_lang(lang_or_locale: &str) -> bool {
    let lang = lang_or_locale
        .split(|c| c == '-' || c == '_')
        .next()
        .unwrap_or_default()
        .to_lowercase();
    matches!(lang.as_str(), "zh" | "ja" | "ko")
}

fn resolve_lang(saved_lang: &str, locale: &str, cjk_fallback: bool) -> String {
    let locale = locale.to_lowercase();
    let mut lang = saved_lang.to_lowercase();
    if cjk_fallback && is_cjk_lang(&lang) {
        return "en".to_owned();
    }
    if lang.is_empty() {
        // zh_CN on Linux, zh-Hans-CN on mac, zh_CN_#Hans on Android
        if locale.starts_with("zh") {
            lang = (if locale.contains("tw") {
                "zh-tw"
            } else {
                "zh-cn"
            })
            .to_owned();
            // Hong Kong, Macao and the Hant script use Traditional Chinese.
            if !locale.contains("hans") && ["hk", "mo", "hant"].iter().any(|x| locale.contains(x)) {
                lang = "zh-tw".to_owned();
            }
        }
    }
    if lang.is_empty() {
        lang = "en".to_owned();
    }
    if cjk_fallback && is_cjk_lang(&lang) {
        "en".to_owned()
    } else {
        lang
    }
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub fn translate(name: String) -> String {
    let locale = sys_locale::get_locale().unwrap_or_default();
    translate_locale(name, &locale)
}

pub fn translate_locale(name: String, locale: &str) -> String {
    let lang = resolve_lang(
        &hbb_common::config::LocalConfig::get_option("lang"),
        locale,
        cjk_ui_unavailable(),
    );
    let m = match lang.as_str() {
        "zh-cn" => cn::T.deref(),
        "zh-tw" => tw::T.deref(),
        _ => en::T.deref(),
    };
    let (name, placeholder_value) = extract_placeholder(&name);
    let replace = |s: &&str| {
        let mut s = s.to_string();
        if let Some(value) = placeholder_value.as_ref() {
            s = s.replace("{}", &value);
        }
        if !crate::is_rustdesk() {
            if s.contains("RustDesk")
                && !name.starts_with("upgrade_rustdesk_server_pro")
                && name != "powered_by_me"
            {
                let app_name = crate::get_app_name();
                if !app_name.contains("RustDesk") {
                    s = s.replace("RustDesk", &app_name);
                } else {
                    // https://github.com/rustdesk/rustdesk-server-pro/issues/845
                    // If app_name contains "RustDesk" (e.g., "RustDesk-Admin"), we need to avoid
                    // replacing "RustDesk" within the already-substituted app_name, which would
                    // cause duplication like "RustDesk-Admin" -> "RustDesk-Admin-Admin".
                    //
                    // app_name only contains alphanumeric and hyphen.
                    const PLACEHOLDER: &str = "#A-P-P-N-A-M-E#";
                    if !s.contains(PLACEHOLDER) {
                        s = s.replace(&app_name, PLACEHOLDER);
                        s = s.replace("RustDesk", &app_name);
                        s = s.replace(PLACEHOLDER, &app_name);
                    } else {
                        // It's very unlikely to reach here.
                        // Skip replacement to avoid incorrect result.
                    }
                }
            }
        }
        s
    };
    if let Some(v) = m.get(&name as &str) {
        if !v.is_empty() {
            return replace(v);
        }
    }
    if lang != "en" {
        if let Some(v) = en::T.get(&name as &str) {
            if !v.is_empty() {
                return replace(v);
            }
        }
    }
    replace(&name.as_str())
}

// Matching pattern is {}
// Write {value} in the UI and {} in the translation file
//
// Example:
// Write in the UI: translate("There are {24} hours in a day")
// Write in the translation file: ("There are {} hours in a day", "{} hours make up a day")
fn extract_placeholder(input: &str) -> (String, Option<String>) {
    if let Ok(re) = Regex::new(r#"\{(.*?)\}"#) {
        if let Some(captures) = re.captures(input) {
            if let Some(inner_match) = captures.get(1) {
                let name = re.replace(input, "{}").to_string();
                let value = inner_match.as_str().to_string();
                return (name, Some(value));
            }
        }
    }
    (input.to_string(), None)
}

mod test {
    #[test]
    fn test_extract_placeholders() {
        use super::extract_placeholder as f;

        assert_eq!(f(""), ("".to_string(), None));
        assert_eq!(
            f("{3} sessions"),
            ("{} sessions".to_string(), Some("3".to_string()))
        );
        assert_eq!(f(" } { "), (" } { ".to_string(), None));
        // Allow empty value
        assert_eq!(
            f("{} sessions"),
            ("{} sessions".to_string(), Some("".to_string()))
        );
        // Match only the first one
        assert_eq!(
            f("{2} times {4} makes {8}"),
            ("{} times {4} makes {8}".to_string(), Some("2".to_string()))
        );
    }

    #[test]
    fn test_resolve_lang_forces_english_for_cjk_locale_when_target_disables_cjk() {
        use super::resolve_lang as f;

        assert_eq!(f("", "zh_CN", true), "en");
        assert_eq!(f("", "ja-JP", true), "en");
        assert_eq!(f("", "ko_KR", true), "en");
    }

    #[test]
    fn test_resolve_lang_preserves_cjk_when_target_allows_cjk() {
        use super::resolve_lang as f;

        assert_eq!(f("zh-cn", "en-US", false), "zh-cn");
        assert_eq!(f("", "zh_TW", false), "zh-tw");
        assert_eq!(f("", "ja-JP", false), "en");
    }

    #[test]
    fn test_resolve_lang_detects_traditional_chinese_for_hong_kong_and_macao() {
        use super::resolve_lang as f;

        assert_eq!(f("", "zh_HK.UTF-8", false), "zh-tw");
        assert_eq!(f("", "zh-Hant-HK", false), "zh-tw");
        assert_eq!(f("", "zh-Hant", false), "zh-tw");
        assert_eq!(f("", "zh_MO", false), "zh-tw");
        assert_eq!(f("", "zh-Hans-HK", false), "zh-cn");
    }

    #[test]
    fn test_translations_keep_the_placeholder_of_their_key() {
        use super::*;

        // translate() puts the caller's value where `{}` is, so a translation without `{}` drops it.
        for table in [&*cn::T, &*tw::T] {
            for (key, value) in table.iter() {
                if key.contains("{}") && !value.is_empty() {
                    assert!(value.contains("{}"), "{key:?} => {value:?}");
                }
            }
        }
    }

    #[test]
    fn test_translations_keep_the_placeholders_of_their_english_text() {
        use super::*;

        // Some callers fill `{}` themselves (Dart `.replaceAll('{}', ...)`), so the English text,
        // not only the key, decides how many `{}` a translation needs.
        for table in [&*cn::T, &*tw::T] {
            for (key, value) in table.iter() {
                if value.is_empty() {
                    continue;
                }
                let english = en::T.get(key).filter(|v| !v.is_empty()).unwrap_or(key);
                assert_eq!(
                    english.matches("{}").count(),
                    value.matches("{}").count(),
                    "{key:?} => {value:?}"
                );
            }
        }
    }

    #[test]
    fn test_translations_spell_the_app_name_as_rustdesk() {
        use super::*;

        // translate() swaps the exact "RustDesk" for a custom client's name, so any other
        // spelling stays visible in custom clients.
        let re = hbb_common::regex::Regex::new(r"(?i)\brus?t?desk\b").unwrap();
        for table in [&*cn::T, &*tw::T] {
            for (key, value) in table.iter() {
                for found in re.find_iter(value) {
                    assert_eq!(found.as_str(), "RustDesk", "{key:?} => {value:?}");
                }
            }
        }
    }

    #[test]
    fn test_id_input_tips_show_the_syntax_the_id_field_accepts() {
        use super::*;

        // The ID field parses `<id>@<server>?key=<key>` and `<id>@public` literally.
        let query = hbb_common::regex::Regex::new(r"\?(\w+)=").unwrap();
        for table in [&*cn::T, &*tw::T] {
            for key in ["id_input_tip", "web_id_input_tip"] {
                let value = table[key];
                if value.is_empty() {
                    continue;
                }
                assert!(value.contains("?key="), "{key:?} => {value:?}");
                assert!(
                    value.contains("<id>@public") || value.contains("<ID>@public"),
                    "{key:?} => {value:?}"
                );
                for found in query.captures_iter(value) {
                    assert_eq!(&found[1], "key", "{key:?} => {value:?}");
                }
            }
        }
    }
}
