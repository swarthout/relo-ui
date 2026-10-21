//! XML spans use byte offsets and Unicode scalar columns. Index positions once:
//! roxmltree's text_pos_at scans the source and is intended for errors, whereas
//! compilation records a position for every element and attribute.
pub(crate) struct SourceMap {
    length: u32,
    lines: Vec<(u32, u32)>,
    wide: Vec<(u32, u32)>,
}
impl SourceMap {
    pub fn new(source: &str) -> Self {
        let mut lines = vec![(0, 0)];
        let mut wide = Vec::new();
        let mut extra = 0;
        for (byte, character) in source.char_indices() {
            let end = (byte + character.len_utf8()) as u32;
            if character.len_utf8() > 1 {
                extra += character.len_utf8() as u32 - 1;
                wide.push((end, extra));
            }
            if character == '\n' {
                lines.push((end, extra));
            }
        }
        Self {
            length: source.len() as u32,
            lines,
            wide,
        }
    }
    pub fn position(&self, byte: usize) -> roxmltree::TextPos {
        let byte = byte.min(self.length as usize) as u32;
        let row = self.lines.partition_point(|(start, _)| *start <= byte) - 1;
        let (start, line_extra) = self.lines[row];
        let wide = self.wide.partition_point(|(end, _)| *end <= byte);
        let extra = wide.checked_sub(1).map_or(0, |index| self.wide[index].1);
        roxmltree::TextPos::new(row as u32 + 1, byte - start - (extra - line_extra) + 1)
    }
}
#[cfg(test)]
mod tests {
    use super::SourceMap;
    #[test]
    fn positions_match_xml_unicode_crlf_and_end_of_input() {
        for source in [
            "<Column><Text text='same line'/></Column>",
            "<Column>\r\n<Text text='é🚀'/>\n\t<Text text='漢字'/>\r</Column>",
            "<?xml version='1.0'?>\n<é attr='e\u{301}'>🐱</é>",
        ] {
            let document = roxmltree::Document::parse(source).unwrap();
            let map = SourceMap::new(source);
            for offset in (0..=source.len())
                .filter(|offset| source.is_char_boundary(*offset))
                .chain([source.len() + 100])
            {
                assert_eq!(map.position(offset), document.text_pos_at(offset));
            }
        }
    }
}
