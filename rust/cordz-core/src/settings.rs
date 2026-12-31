//! Settings model: every Cordz key lives under the `cordz.` namespace
//! in NSUserDefaults (cordz.mod.<id>, cordz.design.*, cordz.diag.*,
//! cordz.astral.*, cordz.plugin.<id>.*). Validation here keeps imports
//! and backups from writing outside that namespace.

pub fn key_valid(key: &str) -> bool {
    let Some(rest) = key.strip_prefix("cordz.") else {
        return false;
    };
    !rest.is_empty()
        && key.len() <= 256
        && !rest.starts_with('.')
        && !key.contains("..")
        && key
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.'))
}

/// What's New shows once per version: show when the seen version
/// differs from the current one, never reshow for the same version.
pub fn whats_new_should_show(seen_version: &str, current_version: &str) -> bool {
    !current_version.is_empty() && seen_version != current_version
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keys_stay_in_namespace() {
        assert!(key_valid("cordz.mod.clear-urls"));
        assert!(key_valid("cordz.design.theme"));
        assert!(key_valid("cordz.diag.network.rewrites"));
        assert!(!key_valid("mod.clear-urls"));
        assert!(!key_valid("cordz."));
        assert!(!key_valid("cordz..mod"));
        assert!(!key_valid("cordz.mod.x y"));
        assert!(!key_valid(""));
    }

    #[test]
    fn whats_new_once_per_version() {
        assert!(whats_new_should_show("", "1.0.0-beta.12"));
        assert!(whats_new_should_show("1.0.0-beta.11", "1.0.0-beta.12"));
        assert!(!whats_new_should_show("1.0.0-beta.12", "1.0.0-beta.12"));
        assert!(!whats_new_should_show("1.0.0-beta.12", ""));
    }
}
