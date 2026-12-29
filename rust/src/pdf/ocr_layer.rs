use crate::api::pdf_api::OcrPageInput;
use std::fmt::Write as _;

/// Sanitizes Unicode text into WinAnsi/Latin-1 PDF literal string content using ASCII + octal escapes.
pub fn sanitize_and_escape_pdf_text(input: &str) -> String {
    let mut out = String::with_capacity(input.len() + 12);
    for ch in input.chars() {
        let code = ch as u32;
        if (0x20..=0x7E).contains(&code) {
            match ch {
                '(' => out.push_str("\\("),
                ')' => out.push_str("\\)"),
                '\\' => out.push_str("\\\\"),
                other => out.push(other),
            }
        } else if (0xA0..=0xFF).contains(&code) {
            let _ = write!(out, "\\{:03o}", code);
        } else if ch.is_whitespace() {
            out.push(' ');
        } else {
            // Common Indonesian/typographic punctuation transliterations
            match ch {
                '\u{2018}' | '\u{2019}' => out.push('\''),
                '\u{201C}' | '\u{201D}' => out.push('"'),
                '\u{2013}' | '\u{2014}' => out.push('-'),
                '\u{2022}' => out.push('*'),
                '\u{2026}' => out.push_str("\\205"),
                '\u{20AC}' => out.push_str("\\200"),
                _ => out.push('?'),
            }
        }
    }
    out
}

/// Appends an invisible searchable PDF text stream (3 Tr) aligned to the BoxFit.contain image box.
pub fn append_invisible_ocr_stream(
    buf: &mut String,
    ocr: &OcrPageInput,
    draw_x: f32,
    draw_y: f32,
    draw_w: f32,
    draw_h: f32,
) {
    if ocr.source_width == 0 || ocr.source_height == 0 || ocr.lines.is_empty() {
        return;
    }

    let sw = ocr.source_width as f32;
    let sh = ocr.source_height as f32;

    for line in &ocr.lines {
        let trimmed = line.text.trim();
        if trimmed.is_empty() {
            continue;
        }
        let escaped = sanitize_and_escape_pdf_text(trimmed);
        if escaped.is_empty() {
            continue;
        }

        let nx = (line.left / sw).clamp(0.0, 1.0);
        let ny = (line.top / sh).clamp(0.0, 1.0);
        let nw = (line.width / sw).clamp(0.005, 1.0);
        let nh = (line.height / sh).clamp(0.005, 1.0);

        let x_pt = draw_x + nx * draw_w;
        let line_h_pt = (nh * draw_h).max(4.0);
        // Flip Y from top-left image origin to bottom-left PDF origin
        let y_pt = (draw_y + draw_h - (ny * draw_h) - line_h_pt * 0.84).max(0.0);
        let font_size_pt = (line_h_pt * 0.84).clamp(4.0, 72.0);

        let target_w_pt = (nw * draw_w).max(4.0);
        let approx_glyph_w = (trimmed.chars().count().max(1) as f32) * font_size_pt * 0.52;
        let tz_pct = ((target_w_pt / approx_glyph_w) * 100.0).clamp(40.0, 240.0);

        let _ = writeln!(
            buf,
            "BT\n/F1 {:.2} Tf\n3 Tr\n{:.1} Tz\n1 0 0 1 {:.2} {:.2} Tm\n({}) Tj\nET",
            font_size_pt, tz_pct, x_pt, y_pt, escaped
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn text_is_written_in_the_encoding_of_the_font() {
        assert_eq!(sanitize_and_escape_pdf_text("a (1) \\"), "a \\(1\\) \\\\");
        assert_eq!(sanitize_and_escape_pdf_text("Résumé 5"), "R\\351sum\\351 5");
        assert_eq!(
            sanitize_and_escape_pdf_text("\u{201C}Ma\u{2019}ruf\u{201D} \u{20AC}5\u{2026}"),
            "\"Ma'ruf\" \\2005\\205"
        );
    }
}
