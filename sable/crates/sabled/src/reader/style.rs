//! The little of a book's style sheets that the Reader keeps: how its
//! paragraphs are set, and which words stand out.

/// What a rule says; `None` for nothing.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Style {
    pub align: Option<&'static str>,
    /// The first line's, in em.
    pub indent: Option<f32>,
    pub bold: Option<bool>,
    pub italic: Option<bool>,
    pub small_caps: Option<bool>,
}

impl Style {
    /// `later`, and this where it says nothing.
    fn under(self, later: Self) -> Self {
        Self {
            align: later.align.or(self.align),
            indent: later.indent.or(self.indent),
            bold: later.bold.or(self.bold),
            italic: later.italic.or(self.italic),
            small_caps: later.small_caps.or(self.small_caps),
        }
    }
}

/// Rules for one tag, one class, or both; "" for any.
#[derive(Clone, Debug, Default)]
pub struct Sheet(Vec<(String, String, Style)>);

/// Of `name: value; …`.
pub fn declared(body: &str) -> Style {
    let mut style = Style::default();
    for (name, value) in body.split(';').filter_map(|line| line.split_once(':')) {
        let value = value.trim().to_ascii_lowercase();
        let value = value.trim_end_matches("!important").trim_end();
        match name.trim().to_ascii_lowercase().as_str() {
            "text-align" | "-epub-text-align" => style.align = aligned(value),
            "text-indent" => style.indent = length(value),
            "font-weight" => {
                style.bold = match value {
                    "bold" | "bolder" => Some(true),
                    "normal" | "lighter" => Some(false),
                    n => n.parse::<u32>().ok().map(|n| n >= 600),
                }
            }
            "font-style" => {
                style.italic = Some(value.starts_with("italic") || value.starts_with("oblique"));
            }
            "font-variant" | "font-variant-caps" => {
                style.small_caps = Some(value.contains("small-caps"));
            }
            _ => {}
        }
    }
    style
}

pub fn aligned(value: &str) -> Option<&'static str> {
    Some(match value {
        "left" | "start" => "left",
        "right" | "end" => "right",
        "center" => "center",
        "justify" => "justify",
        _ => return None,
    })
}

/// A length in em, no longer than would leave room for the line.
fn length(value: &str) -> Option<f32> {
    let unit = value.find(|c: char| c.is_ascii_alphabetic() || c == '%');
    let (number, unit) = value.split_at(unit.unwrap_or(value.len()));
    let number: f32 = number.trim().parse().ok()?;
    let em = match unit {
        "em" | "rem" | "" => number,
        "ex" | "ch" => number / 2.0,
        "px" => number / 16.0,
        "pt" => number / 12.0,
        "%" => number / 4.0,
        _ => return None,
    };
    // Lines that hang out to the left would be cut off.
    Some(em.clamp(0.0, 6.0))
}

impl Sheet {
    /// Adds the rules of `css`. Those for what stands within something else
    /// are left out, as is what is only for print or a wide screen.
    pub fn read(&mut self, css: &str) {
        let mut text = String::with_capacity(css.len());
        let mut rest = css;
        while let Some(at) = rest.find("/*") {
            text.push_str(&rest[..at]);
            rest = rest[at..]
                .find("*/")
                .map_or("", |end| &rest[at + end + 2..]);
        }
        text.push_str(rest);
        let mut rest = text.as_str();
        while let Some(open) = rest.find('{') {
            let head = &rest[..open];
            // `@import "x";` and its like end before the rule begins.
            let head = head.rsplit(';').next().unwrap_or_default().trim();
            let mut deep = 0_usize;
            let close = rest[open..]
                .bytes()
                .position(|b| {
                    match b {
                        b'{' => deep += 1,
                        b'}' => deep -= 1,
                        _ => {}
                    }
                    deep == 0
                })
                .map_or(rest.len(), |end| open + end);
            let body = &rest[open + 1..close.max(open + 1)];
            rest = rest.get(close + 1..).unwrap_or_default();
            if head.starts_with('@') {
                continue;
            }
            let style = declared(body);
            if style == Style::default() {
                continue;
            }
            for one in head.split(',').map(str::trim) {
                let one = one.strip_prefix("body ").unwrap_or(one).trim();
                let (tag, class) = one.split_once('.').unwrap_or((one, ""));
                let plain = |name: &str| {
                    name.chars()
                        .all(|c| c.is_alphanumeric() || matches!(c, '-' | '_'))
                };
                if plain(tag) && plain(class) && !(one.is_empty() || one.ends_with('.')) {
                    self.0
                        .push((tag.to_ascii_lowercase(), class.to_owned(), style));
                }
            }
        }
    }

    /// What they come to for a `tag` of these classes.
    pub fn of(&self, tag: &str, classes: &str) -> Style {
        let has = |class: &str| classes.split_whitespace().any(|c| c == class);
        let mut style = Style::default();
        // The closer a rule fits, the more it counts.
        for (by_tag, by_class) in [(true, false), (false, true), (true, true)] {
            for (name, class, rule) in &self.0 {
                if (!name.is_empty(), !class.is_empty()) == (by_tag, by_class)
                    && (!by_tag || name == tag)
                    && (!by_class || has(class))
                {
                    style = style.under(*rule);
                }
            }
        }
        style
    }
}

#[cfg(test)]
mod tests {
    use super::{Sheet, Style};

    #[test]
    fn the_closest_rule_counts() {
        let mut sheet = Sheet::default();
        sheet.read(
            "@charset 'utf-8'; @import url(x.css); /* p { text-align: right } */
            p { text-indent: 1.5em; text-align: justify; }
            p.first, .none { text-indent: 0 }
            .poem i { font-style: normal } .strong { font-weight: 700 }
            @media print { p { text-align: right } }
            .c { text-align: center !important; font-variant: small-caps }",
        );
        let p = sheet.of("p", "");
        assert_eq!((p.align, p.indent), (Some("justify"), Some(1.5)));
        assert_eq!(sheet.of("p", "first big").indent, Some(0.0));
        let c = sheet.of("p", "c strong");
        assert_eq!(
            (c.align, c.bold, c.small_caps),
            (Some("center"), Some(true), Some(true))
        );
        assert_eq!(sheet.of("i", ""), Style::default());
        // Cut short, or no sheet at all.
        for junk in [
            "p {",
            "}",
            "{",
            "p { text-align",
            "/*",
            ".{}",
            "p{}}}",
            "@media {{",
        ] {
            Sheet::default().read(junk);
        }
    }
}
