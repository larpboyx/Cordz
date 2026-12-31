//! Plugin lifecycle and permission model.
//!
//! Behavior studied from astral's plugin system (original code):
//! plugins are installed disabled, permissions are declared up front
//! and shown before enabling, enabling starts the plugin immediately
//! (no relaunch), disabling stops it immediately, a start failure
//! leaves the plugin disabled with the reason recorded, and one
//! plugin's failure never affects the others.

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(i32)]
pub enum State {
    Disabled = 0,
    Starting = 1,
    Running = 2,
    Failed = 3,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(i32)]
pub enum Event {
    Enable = 0,
    StartOk = 1,
    StartFailed = 2,
    Disable = 3,
    Delete = 4,
}

impl State {
    pub fn from_i32(v: i32) -> Option<Self> {
        Some(match v {
            0 => State::Disabled,
            1 => State::Starting,
            2 => State::Running,
            3 => State::Failed,
            _ => return None,
        })
    }
}

impl Event {
    pub fn from_i32(v: i32) -> Option<Self> {
        Some(match v {
            0 => Event::Enable,
            1 => Event::StartOk,
            2 => Event::StartFailed,
            3 => Event::Disable,
            4 => Event::Delete,
            _ => return None,
        })
    }
}

/// The lifecycle state machine. Invalid transitions return None and the
/// caller keeps the old state (never a half-enabled plugin).
pub fn transition(state: State, event: Event) -> Option<State> {
    use Event::*;
    use State::*;
    Some(match (state, event) {
        (Disabled, Enable) | (Failed, Enable) => Starting,
        (Starting, StartOk) => Running,
        (Starting, StartFailed) => Failed,
        (Running, Disable) | (Starting, Disable) | (Failed, Disable) => Disabled,
        // Delete is allowed from any state; the plugin is gone, which
        // the shell records as disabled + removed.
        (_, Delete) => Disabled,
        _ => return None,
    })
}

/// Exact-match permission check against the declared list. A plugin
/// gets only what its manifest declared and the user saw on the
/// permissions sheet — no prefix or wildcard matching.
pub fn permission_allowed(declared_csv: &str, permission: &str) -> bool {
    let permission = permission.trim();
    if permission.is_empty() {
        return false;
    }
    declared_csv
        .split(',')
        .any(|declared| declared.trim() == permission)
}

/// Per-plugin storage keys are namespaced so one plugin cannot read
/// another's data: `cordz.plugin.<id>.<key>`, both parts restricted to
/// safe characters.
pub fn storage_key(plugin_id: &str, key: &str) -> Option<String> {
    fn safe(s: &str) -> bool {
        !s.is_empty()
            && s.len() <= 128
            && s.chars()
                .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.'))
            && !s.starts_with('.')
            && !s.contains("..")
    }
    if safe(plugin_id) && safe(key) {
        Some(format!("cordz.plugin.{plugin_id}.{key}"))
    } else {
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lifecycle_happy_path() {
        let s = transition(State::Disabled, Event::Enable).unwrap();
        assert_eq!(s, State::Starting);
        let s = transition(s, Event::StartOk).unwrap();
        assert_eq!(s, State::Running);
        assert_eq!(transition(s, Event::Disable), Some(State::Disabled));
    }

    #[test]
    fn lifecycle_failure_and_retry() {
        let s = transition(State::Starting, Event::StartFailed).unwrap();
        assert_eq!(s, State::Failed);
        // failed plugin can be retried or switched off
        assert_eq!(transition(s, Event::Enable), Some(State::Starting));
        assert_eq!(transition(s, Event::Disable), Some(State::Disabled));
    }

    #[test]
    fn lifecycle_invalid_transitions() {
        assert_eq!(transition(State::Disabled, Event::StartOk), None);
        assert_eq!(transition(State::Running, Event::Enable), None);
        assert_eq!(transition(State::Disabled, Event::Disable), None);
        assert_eq!(transition(State::Running, Event::Delete), Some(State::Disabled));
    }

    #[test]
    fn permissions_exact_match_only() {
        assert!(permission_allowed("storage,network,ui", "network"));
        assert!(permission_allowed("storage, network", "network"));
        assert!(!permission_allowed("storage,network", "net"));
        assert!(!permission_allowed("storage,network", "network.hosts"));
        assert!(!permission_allowed("", "storage"));
        assert!(!permission_allowed("storage", ""));
    }

    #[test]
    fn storage_keys_namespaced_and_safe() {
        assert_eq!(
            storage_key("my-plugin", "count").as_deref(),
            Some("cordz.plugin.my-plugin.count")
        );
        assert!(storage_key("../evil", "x").is_none());
        assert!(storage_key("ok", "../x").is_none());
        assert!(storage_key("", "x").is_none());
        assert!(storage_key("ok", "").is_none());
    }
}
