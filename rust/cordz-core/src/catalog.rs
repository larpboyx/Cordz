//! Catalog status model. Statuses stay honest: implemented means a
//! real code path fires, partial means real code on an unreliable
//! surface, coming means no honest route yet. Unknown statuses are
//! counted separately so a typo can never inflate the working count.

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Counts {
    pub implemented: u32,
    pub partial: u32,
    pub coming: u32,
    pub unknown: u32,
}

pub fn count_statuses(statuses_csv: &str) -> Counts {
    let mut counts = Counts::default();
    for status in statuses_csv.split(',') {
        match status.trim() {
            "" => {}
            "implemented" => counts.implemented += 1,
            "partial" => counts.partial += 1,
            "coming" => counts.coming += 1,
            _ => counts.unknown += 1,
        }
    }
    counts
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn counts_each_status() {
        let c = count_statuses("implemented,partial,coming,implemented");
        assert_eq!(
            c,
            Counts { implemented: 2, partial: 1, coming: 1, unknown: 0 }
        );
    }

    #[test]
    fn unknown_never_inflates() {
        let c = count_statuses("implemented,working,Implemented,,partial");
        assert_eq!(c.implemented, 1);
        assert_eq!(c.partial, 1);
        assert_eq!(c.unknown, 2);
    }

    #[test]
    fn empty_is_zero() {
        assert_eq!(count_statuses(""), Counts::default());
    }
}
