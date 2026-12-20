// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.

use crate::{Error, Result};
use roxmltree::{Document, Node, ParsingOptions};
use std::borrow::Cow;

const WINDOWS_1252_HIGH: [u16; 32] = [
    0x20AC, 0x81, 0x201A, 0x192, 0x201E, 0x2026, 0x2020, 0x2021, 0x2C6, 0x2030, 0x160, 0x2039,
    0x152, 0x8D, 0x17D, 0x8F, 0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x2DC,
    0x2122, 0x161, 0x203A, 0x153, 0x9D, 0x17E, 0x178,
];

fn windows_1252(bytes: &[u8]) -> String {
    let high = |b: u8| char::from_u32(WINDOWS_1252_HIGH[(b - 0x80) as usize] as u32).unwrap_or('?');
    bytes
        .iter()
        .map(|&b| {
            if (0x80..0xA0).contains(&b) {
                high(b)
            } else {
                b as char
            }
        })
        .collect()
}

pub fn text(bytes: &[u8]) -> Result<Cow<'_, str>> {
    if bytes.len() > 8 << 20 {
        return Err(Error::LimitExceeded);
    }
    match bytes {
        [0xff, 0xfe, rest @ ..] | [0xfe, 0xff, rest @ ..] => {
            let (words, tail) = rest.as_chunks::<2>();
            if !tail.is_empty() {
                return Err(Error::InvalidXml);
            }
            let decode = if bytes[0] == 0xff {
                u16::from_le_bytes
            } else {
                u16::from_be_bytes
            };
            char::decode_utf16(words.iter().copied().map(decode))
                .collect::<std::result::Result<String, _>>()
                .map(Cow::Owned)
                .map_err(|_| Error::InvalidXml)
        }
        _ => Ok(match std::str::from_utf8(bytes) {
            Ok(s) => Cow::Borrowed(s),
            Err(_) => Cow::Owned(windows_1252(bytes)),
        }),
    }
}

pub fn parse(text: &str) -> Result<Document<'_>> {
    let options = ParsingOptions {
        allow_dtd: false,
        entity_resolver: None,
        nodes_limit: 100_000,
    };
    let doc = Document::parse_with_options(text, options).map_err(|e| match e {
        roxmltree::Error::NodesLimitReached => Error::LimitExceeded,
        _ => Error::InvalidXml,
    })?;
    for el in doc.descendants().filter(Node::is_element) {
        if el.ancestors().nth(65).is_some() || el.attributes().any(|a| a.value().len() > 65536) {
            return Err(Error::LimitExceeded);
        }
    }
    Ok(doc)
}

pub fn child<'a, 'input>(el: Node<'a, 'input>, tag: &str) -> Option<Node<'a, 'input>> {
    el.children().find(|c| c.tag_name().name() == tag)
}
