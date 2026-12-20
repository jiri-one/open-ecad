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

// A Windows-1252 document can also be valid UTF-8 with a different meaning.
fn declared_encoding(bytes: &[u8]) -> Result<Option<&str>> {
    let Some(header) = bytes
        .strip_prefix(b"<?xml")
        .filter(|s| s.first().is_some_and(u8::is_ascii_whitespace))
    else {
        return Ok(None);
    };
    let end = header
        .windows(2)
        .position(|w| w == b"?>")
        .ok_or(Error::InvalidXml)?;
    let mut attrs = std::str::from_utf8(&header[..end]).map_err(|_| Error::InvalidXml)?;
    while !attrs.trim_start().is_empty() {
        let (key, value) = attrs.split_once('=').ok_or(Error::InvalidXml)?;
        let value = value.trim_start();
        let Some(quote @ ('\'' | '"')) = value.chars().next() else {
            return Err(Error::InvalidXml);
        };
        let (value, rest) = value[1..].split_once(quote).ok_or(Error::InvalidXml)?;
        if key.trim() == "encoding" {
            return Ok(Some(value));
        }
        attrs = rest;
    }
    Ok(None)
}

fn utf16(data: &[u8], little_endian: bool, bom: bool) -> Result<Cow<'_, str>> {
    let (words, tail) = data.as_chunks::<2>();
    if !tail.is_empty() {
        return Err(Error::InvalidXml);
    }
    let decode = if little_endian {
        u16::from_le_bytes
    } else {
        u16::from_be_bytes
    };
    let text = char::decode_utf16(words.iter().copied().map(decode))
        .collect::<std::result::Result<String, _>>()
        .map_err(|_| Error::InvalidXml)?;
    let endian = if little_endian {
        "UTF-16LE"
    } else {
        "UTF-16BE"
    };
    match declared_encoding(text.as_bytes())? {
        Some(enc) if enc.eq_ignore_ascii_case(endian) => (),
        Some(enc) if bom && enc.eq_ignore_ascii_case("UTF-16") => (),
        None if bom => (),
        _ => return Err(Error::InvalidXml),
    }
    Ok(Cow::Owned(text))
}

pub fn text(bytes: &[u8]) -> Result<Cow<'_, str>> {
    if bytes.len() > 8 << 20 {
        return Err(Error::LimitExceeded);
    }
    match bytes {
        [0xff, 0xfe, rest @ ..] | [0xfe, 0xff, rest @ ..] => utf16(rest, bytes[0] == 0xff, true),
        // Without a BOM the initial "<?" suggests byte order, but the declaration must confirm it.
        [b'<', 0, b'?', 0, ..] | [0, b'<', 0, b'?', ..] => utf16(bytes, bytes[0] == b'<', false),
        _ => {
            let (data, bom) = match bytes {
                [0xef, 0xbb, 0xbf, rest @ ..] => (rest, true),
                _ => (bytes, false),
            };
            let encoding = declared_encoding(data)?;
            if let Some(enc) = encoding {
                if !bom
                    && (enc.eq_ignore_ascii_case("windows-1252")
                        || enc.eq_ignore_ascii_case("cp1252"))
                {
                    return Ok(Cow::Owned(windows_1252(data)));
                }
                if !enc.eq_ignore_ascii_case("UTF-8") && !enc.eq_ignore_ascii_case("UTF8") {
                    return Err(Error::InvalidXml);
                }
            }
            match std::str::from_utf8(data) {
                Ok(text) => Ok(Cow::Borrowed(text)),
                Err(_) if encoding.is_none() && !bom => Ok(Cow::Owned(windows_1252(data))),
                Err(_) => Err(Error::InvalidXml),
            }
        }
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
