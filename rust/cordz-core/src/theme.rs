//! Theme palette resolution and color mapping.
//!
//! Model (behavior studied from astral's Design system, original code):
//! a theme is a small set of source colors; surfaces are derived from
//! them, and Discord colors are substituted by value/bucket at draw
//! time. Cordz themes carry accent/bg/card; elevated/text/muted are
//! derived here so every theme recolors the whole client, and switching
//! or removing a theme is a pure function of the palette (the shell
//! keeps each view's original color, so restore is exact).

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Color {
    pub a: u8,
    pub r: u8,
    pub g: u8,
    pub b: u8,
}

impl Color {
    pub fn from_argb(v: u32) -> Self {
        Color {
            a: (v >> 24) as u8,
            r: (v >> 16) as u8,
            g: (v >> 8) as u8,
            b: v as u8,
        }
    }
    pub fn to_argb(self) -> u32 {
        ((self.a as u32) << 24)
            | ((self.r as u32) << 16)
            | ((self.g as u32) << 8)
            | self.b as u32
    }
    /// Parse "#rrggbb", "rrggbb" or "#aarrggbb". Alpha defaults opaque.
    pub fn from_hex(s: &str) -> Option<Self> {
        let clean = s.trim().trim_start_matches('#');
        if clean.len() != 6 && clean.len() != 8 {
            return None;
        }
        let v = u32::from_str_radix(clean, 16).ok()?;
        if clean.len() == 6 {
            Some(Color::from_argb(0xff00_0000 | v))
        } else {
            Some(Color::from_argb(v))
        }
    }
    pub fn blend(self, other: Color, t: f32) -> Color {
        let t = t.clamp(0.0, 1.0);
        let mix = |x: u8, y: u8| (x as f32 + (y as f32 - x as f32) * t).round() as u8;
        Color {
            a: 0xff,
            r: mix(self.r, other.r),
            g: mix(self.g, other.g),
            b: mix(self.b, other.b),
        }
    }
    /// Perceived lightness 0..1 (Rec. 601 luma, matches the shell's
    /// historical bucketing closely enough that themes look unchanged).
    pub fn lightness(self) -> f32 {
        (0.299 * self.r as f32 + 0.587 * self.g as f32 + 0.114 * self.b as f32) / 255.0
    }
    /// Saturation proxy: channel spread 0..1. Saturated colors are role
    /// colors / brand marks and must not be remapped.
    pub fn spread(self) -> f32 {
        let max = self.r.max(self.g).max(self.b) as f32;
        let min = self.r.min(self.g).min(self.b) as f32;
        (max - min) / 255.0
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Palette {
    pub accent: Color,
    pub bg: Color,
    pub card: Color,
    pub elevated: Color,
    pub text: Color,
    pub muted: Color,
}

const WHITE: Color = Color { a: 0xff, r: 0xff, g: 0xff, b: 0xff };
const TEXT_BASE: Color = Color { a: 0xff, r: 0xf2, g: 0xf3, b: 0xf5 };
const MUTED_BASE: Color = Color { a: 0xff, r: 0xb5, g: 0xba, b: 0xc1 };
/// Discord blurple: the one saturated color that maps to the accent.
const BLURPLE: Color = Color { a: 0xff, r: 0x58, g: 0x65, b: 0xf2 };

/// Derive the full palette from a theme's accent/bg/card hex values.
/// Same derivation the ObjC shell used before beta.12, so shipped
/// themes look identical.
pub fn resolve_palette(accent_hex: &str, bg_hex: &str, card_hex: &str) -> Option<Palette> {
    let accent = Color::from_hex(accent_hex)?;
    let bg = Color::from_hex(bg_hex)?;
    let card = Color::from_hex(card_hex)?;
    Some(Palette {
        accent,
        bg,
        card,
        elevated: card.blend(WHITE, 0.10).blend(accent, 0.10),
        text: TEXT_BASE.blend(accent, 0.06),
        muted: MUTED_BASE.blend(accent, 0.10),
    })
}

/// Map one Discord color through the palette by lightness bucket:
/// near-black surfaces -> bg, dark cards -> card, raised dark ->
/// elevated, near-white -> text, mid grey -> muted, blurple -> accent.
/// Saturated colors (role colors, status, brand marks) and
/// already-palette colors pass through untouched, which makes the map
/// idempotent: applying it twice changes nothing the second time.
pub fn map_color(color: Color, palette: &Palette) -> Color {
    if color.a == 0 {
        return color;
    }
    let rgb = Color { a: 0xff, ..color };
    if [palette.accent, palette.bg, palette.card, palette.elevated, palette.text, palette.muted]
        .contains(&rgb)
    {
        return color;
    }
    if rgb == BLURPLE {
        return Color { a: color.a, ..palette.accent };
    }
    if color.spread() > 0.35 {
        return color; // role/status/brand color: leave it alone
    }
    let l = color.lightness();
    let mapped = if l < 0.07 {
        palette.bg
    } else if l < 0.16 {
        palette.card
    } else if l < 0.28 {
        palette.elevated
    } else if l > 0.82 {
        palette.text
    } else if (0.35..0.75).contains(&l) {
        palette.muted
    } else {
        return color;
    };
    Color { a: color.a, ..mapped }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pink() -> Palette {
        resolve_palette("#ff6fb5", "#0b0b10", "#17161a").unwrap()
    }

    #[test]
    fn hex_parsing() {
        assert_eq!(Color::from_hex("#ff6fb5").unwrap().to_argb(), 0xffff_6fb5);
        assert_eq!(Color::from_hex("ff6fb5").unwrap().to_argb(), 0xffff_6fb5);
        assert_eq!(Color::from_hex("#80ff6fb5").unwrap().a, 0x80);
        assert!(Color::from_hex("#xyz").is_none());
        assert!(Color::from_hex("").is_none());
        assert!(Color::from_hex("#12345").is_none());
    }

    #[test]
    fn palette_derivation_matches_shell_history() {
        let p = pink();
        assert_eq!(p.accent.to_argb(), 0xffff_6fb5);
        assert_eq!(p.bg.to_argb(), 0xff0b_0b10);
        assert_eq!(p.card.to_argb(), 0xff17_161a);
        // elevated is lighter than card; text near-white; muted mid.
        assert!(p.elevated.lightness() > p.card.lightness());
        assert!(p.text.lightness() > 0.85);
        assert!((0.5..0.85).contains(&p.muted.lightness()));
    }

    #[test]
    fn mapping_buckets() {
        let p = pink();
        // Discord dark surfaces
        assert_eq!(map_color(Color::from_hex("#1a1a1e").unwrap(), &p), p.card);
        assert_eq!(map_color(Color::from_hex("#050505").unwrap(), &p), p.bg);
        assert_eq!(map_color(Color::from_hex("#f2f3f5").unwrap(), &p), p.text);
        assert_eq!(map_color(Color::from_hex("#949ba4").unwrap(), &p), p.muted);
        // blurple -> accent
        assert_eq!(map_color(BLURPLE, &p), p.accent);
    }

    #[test]
    fn mapping_leaves_saturated_and_is_idempotent() {
        let p = pink();
        let role_red = Color::from_hex("#e74c3c").unwrap();
        assert_eq!(map_color(role_red, &p), role_red);
        let green_status = Color::from_hex("#23a55a").unwrap();
        assert_eq!(map_color(green_status, &p), green_status);
        for hex in ["#1a1a1e", "#2c2c32", "#f2f3f5", "#949ba4", "#5865f2"] {
            let once = map_color(Color::from_hex(hex).unwrap(), &p);
            assert_eq!(map_color(once, &p), once, "not idempotent for {hex}");
        }
        // transparent stays transparent
        assert_eq!(map_color(Color::from_argb(0), &p).to_argb(), 0);
    }
}
