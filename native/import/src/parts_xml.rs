// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.

use crate::{Budget, Error, Result, archive::Files, edz::Links, xml};
use roxmltree::Node;
use serde::Serialize;
use std::collections::{BTreeMap, BTreeSet};

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Part {
    number: String,
    variant: String,
    manufacturer: String,
    order_number: String,
    type_number: String,
    descriptions: BTreeMap<String, String>,
    width_mm: f64,
    height_mm: f64,
    depth_mm: f64,
    connections: Vec<Connection>,
    #[serde(flatten)]
    pub links: Links,
}

#[derive(Clone, Serialize)]
struct Connection {
    name: String,
    position: Option<[f64; 3]>,
    direction: Option<[f64; 3]>,
}

fn is_language(code: &str) -> bool {
    let b = code.as_bytes();
    b.len() == 5
        && b[2] == b'_'
        && [b[0], b[1], b[3], b[4]]
            .iter()
            .all(|c| c.is_ascii_alphabetic() || *c == b'?')
}

fn language_entries(value: &str) -> Vec<(String, String)> {
    if !value.contains('@') {
        return Vec::new();
    }
    let mut segments: Vec<&str> = value.split(';').collect();
    if segments.last().is_some_and(|s| s.trim().is_empty()) {
        segments.pop();
    }
    let mut raw: Vec<(&str, String)> = Vec::new();
    for seg in segments {
        match seg
            .trim_start()
            .trim_start_matches('/')
            .split_once('@')
            .filter(|(l, _)| is_language(l.trim()))
        {
            Some((l, t)) => raw.push((l.trim(), t.to_string())),
            None => {
                if let Some((_, t)) = raw.last_mut() {
                    t.push(';');
                    t.push_str(seg);
                }
            }
        }
    }
    raw.iter()
        .map(|(l, t)| (l.to_string(), t.trim()))
        .map(|(l, t)| {
            (
                l,
                t.strip_prefix("{{")
                    .and_then(|t| t.strip_suffix("}}"))
                    .unwrap_or(t)
                    .to_string(),
            )
        })
        .collect()
}

pub fn language_text(value: &str) -> String {
    let entries: Vec<(String, String)> = language_entries(value)
        .into_iter()
        .filter(|(_, t)| !t.is_empty())
        .collect();
    for lang in ["en_US", "en_GB", "de_DE", "??_??"] {
        if let Some((_, t)) = entries.iter().find(|(l, _)| l.eq_ignore_ascii_case(lang)) {
            return t.clone();
        }
    }
    entries
        .first()
        .map(|(_, t)| t.clone())
        .unwrap_or_else(|| value.trim().to_string())
}

fn num(v: Option<&str>) -> f64 {
    v.map(|s| s.trim().replace(',', "."))
        .and_then(|s| s.parse::<f64>().ok())
        .filter(|v| v.is_finite() && v.abs() <= 1_000_000.)
        .unwrap_or(0.0)
}

fn pin_name(plug: Option<&str>, name: &str) -> String {
    match plug.map(str::trim).filter(|p| !p.is_empty()) {
        Some(plug) => format!("{plug}.{}", name.trim()),
        None => name.trim().to_string(),
    }
}

fn attr<'a>(el: Node<'a, '_>, name: &str) -> Option<&'a str> {
    el.attributes()
        .find(|a| a.name().eq_ignore_ascii_case(name))
        .map(|a| a.value().trim())
        .filter(|v| !v.is_empty())
}

fn named(el: Node<'_, '_>, name: &str) -> bool {
    el.tag_name().name().eq_ignore_ascii_case(name)
}

fn descriptions(values: [Option<&str>; 3]) -> BTreeMap<String, String> {
    let mut result = BTreeMap::new();
    for raw in values.into_iter().flatten() {
        let mut entries = language_entries(raw);
        if entries.is_empty() {
            entries.push(("??_??".into(), raw.into()));
        }
        let mut seen = BTreeSet::new();
        for (locale, text) in entries {
            if text.is_empty() {
                continue;
            }
            let key = if locale == "??_??" {
                "und".into()
            } else {
                locale.replace('_', "-")
            };
            if !seen.insert(key.clone()) {
                continue;
            }
            let line: &mut String = result.entry(key).or_default();
            if !line.is_empty() {
                line.push('\n');
            }
            line.push_str(&text);
        }
    }
    result
}

fn terminal_points(el: Node<'_, '_>, budget: &mut Budget) -> Result<Vec<Connection>> {
    let mut points = Vec::new();
    for t in el.children().filter(|n| named(*n, "terminalPosition")) {
        let Some(name) = attr(t, "name") else {
            continue;
        };
        let name = pin_name(attr(t, "devicetag"), name);
        budget.charge(96 + name.len())?;
        let v = |a| num(attr(t, a));
        points.push(Connection {
            name,
            position: Some([v("xpos"), v("ypos"), v("zpos")]),
            direction: Some([v("xdir"), -v("ydir"), v("zdir")]),
        });
    }
    Ok(points)
}

fn part_of(
    el: Node<'_, '_>,
    variant: Option<Node<'_, '_>>,
    terminals: &BTreeMap<String, Vec<Connection>>,
    packages: &BTreeMap<String, Links>,
    budget: &mut Budget,
) -> Result<Option<Part>> {
    for node in [Some(el), variant].into_iter().flatten() {
        for a in node.attributes() {
            budget.charge(a.value().len())?;
        }
    }
    let get = |name: &str| {
        variant
            .and_then(|v| attr(v, name))
            .or_else(|| attr(el, name))
    };
    let text = |name| get(name).map(language_text).unwrap_or_default();
    let number = text("P_ARTICLE_PARTNR");
    if number.is_empty() {
        return Ok(None);
    }
    budget.charge(320)?;
    let height = num(get("P_ARTICLE_HEIGHT"));
    let mut connections = Vec::new();
    let mut seen = BTreeSet::new();
    if let Some(points) = get("P_ARTICLE_REF_TERMINAL_NAME").and_then(|n| terminals.get(n)) {
        for point in points {
            budget.charge(96 + point.name.len())?;
            let mut point = point.clone();
            // Front-view coordinates start at the upper edge and grow downwards.
            if let Some(p) = &mut point.position {
                p[1] = height - p[1];
            }
            seen.insert(point.name.clone());
            connections.push(point);
        }
    }
    let owner = variant
        .filter(|v| v.children().any(|c| named(c, "functiontemplate")))
        .unwrap_or(el);
    for t in owner.children().filter(|n| named(*n, "functiontemplate")) {
        let plug = attr(t, "terminalNr");
        for pin in attr(t, "connectionDesignation")
            .unwrap_or_default()
            .split_whitespace()
        {
            budget.charge(96 + pin.len() + plug.unwrap_or_default().len())?;
            let name = pin_name(plug, pin);
            if seen.insert(name.clone()) {
                connections.push(Connection {
                    name,
                    position: None,
                    direction: None,
                });
            }
        }
    }
    let links = packages
        .get(&number)
        .or_else(|| packages.get(attr(el, "P_ARTICLE_PARTNR")?));
    if let Some(links) = links {
        for path in links.macros.iter().chain(&links.pictures) {
            budget.charge(32 + path.len())?;
        }
    }
    Ok(Some(Part {
        number,
        variant: text("P_ARTICLE_VARIANT"),
        manufacturer: text("P_ARTICLE_MANUFACTURER"),
        order_number: text("P_ARTICLE_ORDERNR"),
        type_number: text("P_ARTICLE_TYPENR"),
        descriptions: descriptions(
            ["P_ARTICLE_DESCR1", "P_ARTICLE_DESCR2", "P_ARTICLE_DESCR3"].map(get),
        ),
        width_mm: num(get("P_ARTICLE_WIDTH")),
        height_mm: height,
        depth_mm: num(get("P_ARTICLE_DEPTH")),
        connections,
        links: links.cloned().unwrap_or_default(),
    }))
}

pub fn read(
    files: &Files,
    packages: &BTreeMap<String, Links>,
    budget: &mut Budget,
) -> Result<Vec<Part>> {
    let sources = || {
        files
            .iter()
            .filter(|(path, _)| path.starts_with("items/partxml/") && path.ends_with(".xml"))
    };
    let mut terminals = BTreeMap::new();
    // Definitions can follow their users in another file. Keep only one XML tree at a time.
    for (_, data) in sources() {
        let text = xml::text(data)?;
        let doc = xml::parse(&text)?;
        for el in doc.descendants().filter(|n| named(*n, "terminal")) {
            if let Some(name) = attr(el, "P_PART_TERMINAL_NAME") {
                terminals.insert(name.into(), terminal_points(el, budget)?);
            }
        }
    }
    let mut parts = Vec::new();
    for (_, data) in sources() {
        let text = xml::text(data)?;
        let doc = xml::parse(&text)?;
        for el in doc.descendants().filter(|n| named(*n, "part")) {
            let variants = el.children().filter(|v| named(*v, "variant"));
            let mut add = |variant| -> Result<()> {
                if let Some(p) = part_of(el, variant, &terminals, packages, budget)? {
                    parts.push(p);
                }
                Ok(())
            };
            if variants.clone().next().is_none() {
                add(None)?;
            } else {
                for v in variants {
                    add(Some(v))?;
                }
            }
        }
    }
    if parts.is_empty() {
        return Err(Error::NoParts);
    }
    Ok(parts)
}
