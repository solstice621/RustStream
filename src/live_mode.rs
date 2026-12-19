use base::config::keys;
use hbb_common::config::Config;

pub(crate) const PAIR_ONLY: bool =
    cfg!(all(feature = "flutter", any(windows, target_os = "macos")));

pub(crate) fn enabled() -> bool {
    PAIR_ONLY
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

// Restrict the wire protocol as well as the initial permissions. Keyboard and
// pointer input still have the per-connection grant check in Connection.
pub(crate) fn allows_message(msg: &base::message_proto::Message) -> bool {
    use base::message_proto::{message::Union as M, misc::Union as Control};
    match msg.union.as_ref() {
        Some(M::Misc(inner)) => matches!(
            inner.union.as_ref(),
            Some(
                Control::ChatMessage(_)
                    | Control::Option(_)
                    | Control::AudioFormat(_)
                    | Control::CloseReason(_)
                    | Control::SwitchDisplay(_)
                    | Control::CaptureDisplays(_)
                    | Control::RefreshVideo(_)
                    | Control::RefreshVideoDisplay(_)
                    | Control::VideoReceived(_)
                    | Control::RequestCursorData(_)
                    | Control::FollowCurrentDisplay(_)
                    | Control::AutoAdjustFps(_)
                    | Control::ClientRecordStatus(_)
            )
        ),
        Some(
            M::LoginRequest(_)
            | M::Auth2fa(_)
            | M::TestDelay(_)
            | M::AudioFrame(_)
            | M::VoiceCallRequest(_)
            | M::VoiceCallResponse(_)
            | M::MouseEvent(_)
            | M::PointerDeviceEvent(_)
            | M::KeyEvent(_),
        ) => true,
        _ => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn live_mode_filters_privileged_wire_messages() {
        use base::message_proto::{Message, Misc};
        let mut msg = Message::new();
        let mut misc = Misc::new();
        misc.set_stop_service(true);
        msg.set_misc(misc);
        assert!(!allows_message(&msg));
        msg.set_clipboard(Default::default());
        assert!(!allows_message(&msg));
        msg.set_voice_call_request(Default::default());
        assert!(allows_message(&msg));
        let mut chat = Misc::new();
        chat.set_chat_message(Default::default());
        msg.set_misc(chat);
        assert!(allows_message(&msg));
    }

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
