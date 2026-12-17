use base::config::keys;
use hbb_common::config::Config;

pub(crate) fn enabled() -> bool {
    cfg!(all(feature = "flutter", any(windows, target_os = "macos")))
        && Config::get_bool_option(keys::OPTION_LIVE_MODE_DEFAULT)
}

pub(crate) fn allows_initial_permission(option: &str) -> bool {
    option == keys::OPTION_ENABLE_AUDIO
        && Config::get_option(keys::OPTION_ACCESS_MODE) != "view"
        && Config::get_bool_option(keys::OPTION_ENABLE_AUDIO)
}

#[cfg(any(test, all(feature = "flutter", any(windows, target_os = "macos"))))]
pub(crate) fn viewer_defaults(defaults: &mut std::collections::HashMap<String, String>) {
    // At 1080p the base rate is 2073 kbps. Custom 240% maps to a 4.8x ratio.
    // The existing client caps both values on a public relay.
    for (key, value) in [
        (keys::OPTION_IMAGE_QUALITY, "custom"),
        (keys::OPTION_CUSTOM_IMAGE_QUALITY, "240"),
        (keys::OPTION_CUSTOM_FPS, "60"),
    ] {
        defaults
            .entry(key.to_owned())
            .or_insert_with(|| value.to_owned());
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn live_mode_denies_unattended_control_and_file_access() {
        for option in [
            keys::OPTION_ENABLE_KEYBOARD,
            keys::OPTION_ENABLE_CLIPBOARD,
            keys::OPTION_ENABLE_FILE_TRANSFER,
            keys::OPTION_ENABLE_CAMERA,
            keys::OPTION_ENABLE_TERMINAL,
            keys::OPTION_ENABLE_TUNNEL,
            keys::OPTION_ENABLE_REMOTE_RESTART,
            keys::OPTION_ENABLE_BLOCK_INPUT,
            keys::OPTION_ENABLE_PRIVACY_MODE,
            keys::OPTION_ENABLE_REMOTE_PRINTER,
            keys::OPTION_ENABLE_RECORD_SESSION,
        ] {
            assert!(!allows_initial_permission(option), "{option}");
        }
    }

    #[test]
    fn live_mode_viewer_prefers_hd_without_overwriting_defaults() {
        let mut settings = std::collections::HashMap::new();
        viewer_defaults(&mut settings);
        assert_eq!(settings[keys::OPTION_IMAGE_QUALITY], "custom");
        assert_eq!(settings[keys::OPTION_CUSTOM_IMAGE_QUALITY], "240");
        assert_eq!(settings[keys::OPTION_CUSTOM_FPS], "60");
        settings.insert(keys::OPTION_CUSTOM_FPS.into(), "24".into());
        viewer_defaults(&mut settings);
        assert_eq!(settings[keys::OPTION_CUSTOM_FPS], "24");
    }
}
