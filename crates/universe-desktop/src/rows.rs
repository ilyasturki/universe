use adw::prelude::*;

// A builder's `use_markup(false)` reaches the labels after its title and subtitle: text with `&` or `<` fails to parse.

/// The row with its title and subtitle shown as written.
pub fn plain(row: adw::ActionRow, title: impl AsRef<str>, subtitle: impl AsRef<str>) -> adw::ActionRow {
    row.set_use_markup(false);
    row.set_title(title.as_ref());
    row.set_subtitle(subtitle.as_ref());
    row
}

/// Shown as written but for its `code`: an add-on's words sit among the shipped ones, so no link and no emphasis.
pub fn marked(row: adw::ActionRow, title: impl AsRef<str>, subtitle: impl AsRef<str>) -> adw::ActionRow {
    let subtitle = subtitle.as_ref();
    row.set_use_markup(true);
    row.set_title(&gtk::glib::markup_escape_text(title.as_ref()));
    row.set_subtitle(&coded(subtitle));
    row
}

fn coded(text: &str) -> String {
    let parts: Vec<String> = text.split('`').map(|p| gtk::glib::markup_escape_text(p).to_string()).collect();
    if parts.len().is_multiple_of(2) {
        return parts.join("`");
    }
    parts.iter().enumerate().map(|(n, p)| if n % 2 == 1 { format!("<tt>{p}</tt>") } else { p.clone() }).collect()
}

/// The expander with its title and subtitle shown as written.
pub fn plain_expander(row: adw::ExpanderRow, title: impl AsRef<str>, subtitle: impl AsRef<str>) -> adw::ExpanderRow {
    row.set_use_markup(false);
    row.set_title(title.as_ref());
    row.set_subtitle(subtitle.as_ref());
    row
}

#[cfg(test)]
mod tests {
    #[test]
    fn a_row_shows_code_and_nothing_else_of_markdown_or_markup() {
        assert_eq!(super::coded("Runs `a<b` around"), "Runs <tt>a&lt;b</tt> around");
        for text in ["[site](https://example.org)", "**bold**", "a ` b"] {
            assert_eq!(super::coded(text), text);
        }
        assert_eq!(super::coded("<b>x</b>"), "&lt;b&gt;x&lt;/b&gt;");
    }
}
