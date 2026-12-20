// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.

use crate::{
    Budget, Error, OUTPUT_LIMIT, Result, VERSION,
    archive::{Files, path},
    ema, parts_xml, xml,
};
use base64::{Engine, engine::general_purpose::STANDARD};
use serde::Serialize;
use std::collections::{BTreeMap, BTreeSet};

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Package {
    version: u8,
    parts: Vec<parts_xml::Part>,
    pictures: Vec<Picture>,
    macros: Vec<ema::Macro>,
    missing_assets: Vec<String>,
}

#[derive(Clone, Default, Serialize)]
pub struct Links {
    pub pictures: BTreeSet<String>,
    pub macros: BTreeSet<String>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Picture {
    path: String,
    data_base64: String,
}

fn manifest(bytes: &[u8]) -> Result<BTreeMap<String, Links>> {
    let source = xml::text(bytes)?;
    let doc = xml::parse(&source)?;
    if doc.root_element().tag_name().name() != "manifest" {
        return Err(Error::InvalidManifest);
    }
    let mut packages = BTreeMap::<String, Links>::new();
    for item in doc.descendants().filter(|n| n.tag_name().name() == "item") {
        let kind = item.attribute("type").ok_or(Error::InvalidManifest)?;
        let locator = item.attribute("locator").ok_or(Error::InvalidManifest)?;
        if kind.contains(['/', '\\']) {
            return Err(Error::UnsafePath);
        }
        let key = path(&format!("items/{kind}/{locator}"))?.to_ascii_lowercase();
        let package = item
            .ancestors()
            .find(|p| p.tag_name().name() == "package")
            .ok_or(Error::InvalidManifest)?;
        if package.attribute("type") != Some("part") {
            continue;
        }
        let number = package.attribute("key").ok_or(Error::InvalidManifest)?;
        let links = packages.entry(number.into()).or_default();
        match kind {
            "picture" => {
                links.pictures.insert(key);
            }
            "macro" => {
                links.macros.insert(key);
            }
            _ => {}
        }
    }
    Ok(packages)
}

pub fn read(files: &Files) -> Result<Package> {
    let packages = manifest(files.get("manifest.xml").ok_or(Error::MissingManifest)?)?;
    let mut budget = Budget(OUTPUT_LIMIT);
    let mut parts = parts_xml::read(files, &packages, &mut budget)?;
    if let [part] = &mut parts[..]
        && part.links.pictures.is_empty()
        && part.links.macros.is_empty()
    {
        for key in files.keys() {
            if key.starts_with("items/picture/") {
                part.links.pictures.insert(key.clone());
            } else if key.starts_with("items/macro/") {
                part.links.macros.insert(key.clone());
            }
        }
    }
    let mut pictures = Vec::new();
    let mut macros = Vec::new();
    let mut missing_assets = Vec::new();
    let mut seen = BTreeSet::new();
    for part in &parts {
        for key in part.links.pictures.iter().chain(&part.links.macros) {
            if !seen.insert(key) {
                continue;
            }
            let Some(data) = files.get(key) else {
                missing_assets.push(key.clone());
                continue;
            };
            if key.starts_with("items/picture/") {
                budget.charge(data.len().div_ceil(3) * 4)?;
                pictures.push(Picture {
                    path: key.clone(),
                    data_base64: STANDARD.encode(data),
                });
            } else {
                macros.push(ema::decode(key, data, &mut budget)?);
            }
        }
    }
    Ok(Package {
        version: VERSION,
        parts,
        pictures,
        macros,
        missing_assets,
    })
}
