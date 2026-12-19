use base::message_proto::{key_event::Union, ControlKey, KeyEvent, KeyboardMode};
use rdev::Key;

/// Held keys belong to one viewer. A global modifier reset can interrupt the host
/// or another viewer. Keep the original wire encoding for the matching key-up.
#[derive(Default)]
pub(crate) struct HeldModifiers(Vec<(Key, KeyEvent)>);

impl HeldModifiers {
    pub(crate) fn observe(&mut self, event: &KeyEvent, mapped: Option<Key>) {
        let key = match (&event.union, event.mode.enum_value_or(KeyboardMode::Legacy)) {
            (Some(Union::ControlKey(code)), KeyboardMode::Legacy | KeyboardMode::Auto) => {
                match code.enum_value_or(ControlKey::Unknown) {
                    ControlKey::Control => Key::ControlLeft,
                    ControlKey::RControl => Key::ControlRight,
                    ControlKey::Shift => Key::ShiftLeft,
                    ControlKey::RShift => Key::ShiftRight,
                    ControlKey::Alt => Key::Alt,
                    ControlKey::RAlt => Key::AltGr,
                    ControlKey::Meta => Key::MetaLeft,
                    ControlKey::RWin => Key::MetaRight,
                    _ => return,
                }
            }
            #[cfg(windows)]
            (Some(Union::Chr(code) | Union::Win2winHotkey(code)), KeyboardMode::Translate)
                if code >> 16 != 0 =>
            {
                // Windows translation can encode a virtual key in the high word.
                let Some(key) = virtual_modifier(*code) else {
                    return;
                };
                key
            }
            (Some(Union::Chr(_)), KeyboardMode::Map | KeyboardMode::Translate) => {
                let Some(key) = mapped else { return };
                key
            }
            _ => return,
        };
        self.0.retain(|(held, _)| *held != key);
        if event.down && !event.press {
            self.0.push((
                key,
                KeyEvent {
                    mode: event.mode,
                    union: event.union.clone(),
                    ..Default::default()
                },
            ));
        }
    }

    pub(crate) fn releases(&mut self) -> impl Iterator<Item = KeyEvent> + '_ {
        self.0.drain(..).rev().map(|(_, release)| release)
    }
}

#[cfg(any(windows, test))]
fn virtual_modifier(code: u32) -> Option<Key> {
    let key = rdev::win_key_from_keycode(code >> 16);
    crate::keyboard::is_modifier(&key).then_some(key)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn live_mode_releases_only_held_modifiers_once_in_reverse_order() {
        let mut held = HeldModifiers::default();
        let mut event = KeyEvent {
            down: true,
            ..Default::default()
        };
        event.set_control_key(ControlKey::Control);
        held.observe(&event, None);
        held.observe(&event, None);
        event.set_control_key(ControlKey::RShift);
        held.observe(&event, None);
        event.down = false;
        held.observe(&event, None);
        event.set_control_key(ControlKey::Alt);
        event.down = true;
        event.press = true;
        held.observe(&event, None);
        event.press = false;
        event.set_control_key(ControlKey::Meta);
        event.modifiers.push(ControlKey::Control.into());
        held.observe(&event, None);
        event.set_control_key(ControlKey::Space);
        held.observe(&event, None);
        let ups: Vec<_> = held.releases().collect();
        assert_eq!(ups.len(), 2);
        assert_eq!(ups[0].control_key(), ControlKey::Meta);
        assert_eq!(ups[1].control_key(), ControlKey::Control);
        assert!(ups
            .iter()
            .all(|e| !e.down && !e.press && e.modifiers.is_empty()));
        assert_eq!(held.releases().count(), 0);
    }

    #[test]
    fn live_mode_translated_virtual_keys_ignore_text_and_preserve_sides() {
        for key in [Key::Alt, Key::AltGr, Key::ControlRight, Key::MetaLeft] {
            let vk = rdev::win_keycode_from_key(key).unwrap();
            assert_eq!(virtual_modifier((vk << 16) | 0x41), Some(key));
        }
        assert_eq!(virtual_modifier((0x41 << 16) | 0x1d), None);
    }

    #[test]
    fn live_mode_preserves_mapped_and_translated_codes_per_viewer() {
        let mut first = HeldModifiers::default();
        let mut second = HeldModifiers::default();
        let mut event = KeyEvent {
            down: true,
            mode: KeyboardMode::Map.into(),
            ..Default::default()
        };
        let cmd = rdev::macos_keycode_from_key(Key::MetaRight).unwrap();
        event.set_chr(cmd.into());
        first.observe(&event, Some(rdev::macos_key_from_code(cmd)));
        event.mode = KeyboardMode::Translate.into();
        let ctrl = rdev::win_scancode_from_key(Key::ControlRight).unwrap();
        event.set_chr(ctrl);
        second.observe(&event, Some(rdev::win_key_from_scancode(ctrl)));
        let up = first.releases().next().unwrap();
        assert_eq!(up.chr(), u32::from(cmd));
        assert_eq!(up.mode.enum_value(), Ok(KeyboardMode::Map));
        assert!(!up.down);
        let up = second.releases().next().unwrap();
        assert_eq!(up.chr(), ctrl);
        assert_eq!(up.mode.enum_value(), Ok(KeyboardMode::Translate));
        assert!(!up.down);
    }
}
