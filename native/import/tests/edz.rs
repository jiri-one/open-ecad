// SPDX-License-Identifier: GPL-3.0-or-later

mod contacts;

use flate2::{Compression, write::DeflateEncoder};
use rawzip::{CompressionMethod, ZipArchiveWriter};
use serde_json::{Value, json};
use sevenz_rust2::{ArchiveEntry, ArchiveWriter, encoder_options::Lzma2Options};
use std::{
    fs,
    io::{self, Cursor, Read},
    path::Path,
    process::Command,
    sync::atomic::{AtomicUsize, Ordering},
};

const MANIFEST: &str = r#"<manifest><packages><package type="part" key="Demo">
<items><item type="partxml" locator="part.xml"/>
<item type="macro" locator="a\Sketch.ema"/>
<item type="picture" locator="a.png"/>
<item type="picture" locator="missing.jpg"/></items></package></packages></manifest>"#;
const PART: &str = r#"<partsmanagement><part P_ARTICLE_PARTNR="Demo" P_ARTICLE_MANUFACTURER="Test"
P_ARTICLE_TYPENR="t" P_ARTICLE_ORDERNR="o" P_ARTICLE_DESCR1="cs_CZ@Žlutý; popis;en_US@{{Yellow}};"
P_ARTICLE_HEIGHT="50" P_ARTICLE_WIDTH="20,5" P_ARTICLE_DEPTH="3" P_ARTICLE_REF_TERMINAL_NAME="Pins">
<variant P_ARTICLE_VARIANT="A"><functiontemplate terminalNr="X" connectionDesignation="1 2"/></variant>
<variant P_ARTICLE_VARIANT="B" P_ARTICLE_PARTNR="Demo-B" P_ARTICLE_WIDTH="15"/>
</part></partsmanagement>"#;
const POINTS: &str = r#"<partsmanagement><terminal P_PART_TERMINAL_NAME="Pins">
<terminalPosition devicetag="X" name="1" xpos="2" ypos="10" zpos="4" ydir="1"/></terminal></partsmanagement>"#;
const MACRO: &str = r#"<TestPxfRoot Type="WindowMacro" Name="Sketch">
<MacroVariant MacroFuncType="1" VariantId="0" ReferencePoint="3/4">
<ESymLib ID="7" Name="SPECIAL"/>
<O5 A1="d"><S31x5 A532="2/0"/><S32x5 A555="1/2" A556="3/0" A557="0.5"/></O5>
<O144 R9="d"><S40x1201 A762="4/5"><S39x761 A751="0" A752="1" A753="-1" A754="0"/></S40x1201></O144>
<O30 A501="3/4" A511="??_??@Label;"/><O31 A406="1" A532="1/1"/>
<O17 A1261="7" A1262="17" A1263="0" A185="1" A194="X"><S61x183 A1061="1"/><S40x1201 A762="3/4"/></O17>
</MacroVariant></TestPxfRoot>"#;

fn seven_zip(files: &[(&str, &[u8])]) -> Vec<u8> {
    let mut archive = ArchiveWriter::new(Cursor::new(Vec::new())).unwrap();
    archive.set_content_methods(vec![Lzma2Options::from_level(0).into()]);
    for (name, data) in files {
        archive
            .push_archive_entry(ArchiveEntry::new_file(name), Some(*data))
            .unwrap();
    }
    archive.finish().unwrap().into_inner()
}

fn zip(name: &str, mut input: impl Read) -> Vec<u8> {
    let mut archive = ZipArchiveWriter::new(Vec::new());
    let (mut entry, config) = archive
        .new_file(name)
        .compression_method(CompressionMethod::DEFLATE)
        .start()
        .unwrap();
    let mut writer = config.wrap(DeflateEncoder::new(&mut entry, Compression::fast()));
    io::copy(&mut input, &mut writer).unwrap();
    let (encoder, descriptor) = writer.finish().unwrap();
    encoder.finish().unwrap();
    entry.finish(descriptor).unwrap();
    archive.finish().unwrap()
}

fn run(bytes: &[u8], status: i32) -> Value {
    static NEXT: AtomicUsize = AtomicUsize::new(0);
    let path = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
        "synthetic {}.edz",
        NEXT.fetch_add(1, Ordering::Relaxed)
    ));
    fs::write(&path, bytes).unwrap();
    let output = Command::new(env!("CARGO_BIN_EXE_oecad-import"))
        .arg("edz")
        .arg(&path)
        .output()
        .unwrap();
    fs::remove_file(path).unwrap();
    assert_eq!(output.status.code(), Some(status), "{output:?}");
    let result: Value = serde_json::from_slice(&output.stdout).unwrap();
    assert_eq!(result["version"], 1);
    result
}

fn rejects(bytes: &[u8], status: i32, code: &str) {
    assert_eq!(run(bytes, status), json!({"version":1,"code":code}));
}

fn part_package(part: &[u8]) -> Vec<u8> {
    seven_zip(&[
        ("manifest.xml", b"<manifest/>"),
        ("items/partxml/part.xml", part),
    ])
}

#[test]
fn declared_windows_1252_takes_precedence_over_valid_utf8() {
    let part = r#"<part P_ARTICLE_PARTNR="Demo" P_ARTICLE_DESCR1="£"/>"#;
    let declared = format!(r#"<?xml version="1.0" encoding="windows-1252"?>{part}"#);
    let result = run(&part_package(declared.as_bytes()), 0);
    assert_eq!(result["parts"][0]["descriptions"]["und"], "Â£");
    let result = run(&part_package(part.as_bytes()), 0);
    assert_eq!(result["parts"][0]["descriptions"]["und"], "£");
}

#[test]
fn windows_1252_descriptions_keep_czech_and_german_letters() {
    let part =
        b"<part P_ARTICLE_PARTNR='Demo' P_ARTICLE_DESCR1='cs_CZ@\x8elut\xfd;de_DE@Gr\xfc\xdfe;'/>";
    for header in [
        "",
        "<?xml version='1.0'\n encoding = 'WINDOWS-1252' standalone='yes'?>",
    ] {
        let document = [header.as_bytes(), part].concat();
        let result = run(&part_package(&document), 0);
        assert_eq!(
            result["parts"][0]["descriptions"],
            json!({"cs-CZ":"Žlutý","de-DE":"Grüße"})
        );
    }
}

#[test]
fn utf8_descriptions_with_and_without_bom() {
    let part =
        r#"<part P_ARTICLE_PARTNR="Demo" P_ARTICLE_DESCR1="cs_CZ@Žluťoučký kůň;de_DE@Grüße;"/>"#;
    for bom in ["", "\u{feff}"] {
        for header in ["", r#"<?xml version="1.0" encoding="UTF-8"?>"#] {
            let document = format!("{bom}{header}{part}");
            let result = run(&part_package(document.as_bytes()), 0);
            assert_eq!(
                result["parts"][0]["descriptions"],
                json!({"cs-CZ":"Žluťoučký kůň","de-DE":"Grüße"})
            );
        }
    }
}

fn utf16_bytes(xml: &str, order: &str) -> Vec<u8> {
    let encode = if order == "UTF-16LE" {
        u16::to_le_bytes
    } else {
        u16::to_be_bytes
    };
    xml.encode_utf16().flat_map(encode).collect()
}

#[test]
fn utf16_encoding_agrees_with_the_byte_order_mark() {
    for (order, other) in [("UTF-16LE", "UTF-16BE"), ("UTF-16BE", "UTF-16LE")] {
        let document = |encoding: &str| {
            let xml = format!(
                "\u{feff}<?xml version='1.0' encoding='{encoding}'?><part P_ARTICLE_PARTNR='Žlutý'/>"
            );
            utf16_bytes(&xml, order)
        };
        for encoding in ["UTF-16", order] {
            let result = run(&part_package(&document(encoding)), 0);
            assert_eq!(result["parts"][0]["number"], "Žlutý");
        }
        rejects(&part_package(&document(other)), 5, "invalid_xml");
    }
}

#[test]
fn utf16_without_bom_requires_matching_explicit_byte_order() {
    for (order, other) in [("UTF-16LE", "UTF-16BE"), ("UTF-16BE", "UTF-16LE")] {
        let document = |declaration: &str| {
            let xml = format!(
                "<?xml version='1.0'{declaration}?><part P_ARTICLE_PARTNR='A' \
                 P_ARTICLE_DESCR1='cs_CZ@Žluťoučký kůň;de_DE@Grüße;'/>"
            );
            utf16_bytes(&xml, order)
        };
        let mut bytes = document(&format!(" encoding='{order}'"));
        let result = run(&part_package(&bytes), 0);
        assert_eq!(
            result["parts"][0]["descriptions"],
            json!({"cs-CZ":"Žluťoučký kůň","de-DE":"Grüße"})
        );
        bytes.pop();
        rejects(&part_package(&bytes), 5, "invalid_xml");
        for encoding in [other, "UTF-16", "UTF-8"] {
            let bytes = document(&format!(" encoding='{encoding}'"));
            rejects(&part_package(&bytes), 5, "invalid_xml");
        }
        rejects(&part_package(&document("")), 5, "invalid_xml");
    }
}

#[test]
fn invalid_or_conflicting_encodings_are_not_guessed() {
    for document in [
        b"<?xml version='1.0' encoding='utf-8'?><part P_ARTICLE_PARTNR='Gr\xfc\xdfe'/>".as_slice(),
        b"\xef\xbb\xbf<part P_ARTICLE_PARTNR='\xfc'/>",
        b"\xef\xbb\xbf<?xml version='1.0' encoding='windows-1252'?><part P_ARTICLE_PARTNR='A'/>",
        b"<?xml version='1.0' encoding='unknown'?><part P_ARTICLE_PARTNR='A'/>",
    ] {
        rejects(&part_package(document), 5, "invalid_xml");
    }
}

fn macro_package(source: &str) -> Vec<u8> {
    seven_zip(&[
        ("manifest.xml", b"<manifest/>"),
        (
            "items/partxml/part.xml",
            br#"<part P_ARTICLE_PARTNR="Demo"/>"#,
        ),
        ("items/macro/drawing.ema", source.as_bytes()),
    ])
}

fn contacts(body: &str) -> Value {
    contact_view(1, body)
}

fn contact_view(function_type: u32, body: &str) -> Value {
    let source = format!(
        r#"<TestPxfRoot Type="WindowMacro" Name="Test">
        <MacroVariant MacroFuncType="{function_type}" VariantId="0" ReferencePoint="1/2">
        <ESymLib ID="s" Name="SPECIAL"/><ESymLib ID="i" Name="IEC_symbol"/>
        {body}</MacroVariant></TestPxfRoot>"#
    );
    run(&macro_package(&source), 0)["macros"][0]["variants"][0].take()
}

#[test]
fn contact_markers_and_open_boxes_do_not_create_pins() {
    let drawing = contacts(
        r#"<O17 A1261="s" A1262="5"><S90x5 A1662="2/2"/></O17>
        <O17 A1261="s" A1262="4"><S31x5 A532="2/0"/></O17>
        <O17 A1261="s" A1262="12" A185="n"><S61x183><S16x1062 A161="n"/></S61x183>
          <S89x5 A1652="2/2"/></O17>"#,
    );
    let shapes: Vec<_> = drawing["primitives"]
        .as_array()
        .unwrap()
        .iter()
        .map(|p| p["kind"].as_str().unwrap())
        .collect();
    assert_eq!(shapes, ["arc", "line", "line", "line", "line", "line"]);
    assert_eq!(drawing["unresolved"], 0);
}

#[test]
fn single_slot_one_resolves_an_ambiguous_count() {
    let drawing = contacts(
        r#"
        <O17 A1261="s" A1263="0" A1262="17" A185="1"><S61x183 A1061="2">
          <S16x1062 A161="1"/><S16x1062 A161="2"/></S61x183></O17>
        <O17 A1261="s" A1263="0" A1262="17" A185="2"/>
        <O17 A1261="s" A1263="0" A1262="17" A185="2"><S61x183 A1061="2"><S16x1062 A161="1"/></S61x183></O17>
        <O17 A1261="i" A1381="300" A185="3"><S61x183 A1061="2"/></O17>
        <O17 A1261="s" A1263="0" A1262="22" A185="4;5"/>
        <O17 A1261="s" A1263="0" A1262="22" A185="6"/>"#,
    );
    assert_eq!(
        drawing["primitives"],
        json!([{"kind":"connection","name":"2","at":{"x":-1.0,"y":-2.0}}])
    );
    assert_eq!(drawing["unresolved"], 5);
}

#[test]
fn contact_logic_distinguishes_unnamed_pins_from_absent_pins() {
    let drawing = contact_view(
        4,
        r#"
        <O17 A1261="s" A1263="0" A1262="17" A185="" A194="X"><S61x183 A1061="1"/></O17>
        <O17 A1261="s" A1263="0" A1262="17"><S61x183 A1061="0"/></O17>
        <O17 A1261="s" A1263="0" A1262="40" A194="J1"><S61x183 A1063="1"/><S40x1201 A762="10/6"/></O17>
        <O17 A1261="i" A1381="1302"><S61x183><S16x1062 A161="1"/></S61x183></O17>"#,
    );
    assert_eq!(
        drawing["primitives"],
        json!([
            {"kind":"connection","name":"","at":{"x":-1.0,"y":-2.0}},
            {"kind":"connection","name":"J1","at":{"x":9.0,"y":-12.0}},
            {"kind":"connection","name":"","at":{"x":-1.0,"y":2.0}}
        ])
    );
    assert_eq!(drawing["unresolved"], 0);
}

#[test]
fn unnamed_dual_contacts_need_two_definitions() {
    let drawing = contacts(
        r#"
        <O17 A1261="s" A1263="0" A1262="22" A185="K;K"><S61x183 A1061="2">
          <S16x1062 A161="2"/><S16x1062 A161="1"/></S61x183></O17>
        <O17 A1261="s" A1263="0" A1262="393" A185=";"><S61x183 A1063="2"/></O17>"#,
    );
    let names: Vec<_> = drawing["primitives"]
        .as_array()
        .unwrap()
        .iter()
        .map(|p| p["name"].as_str().unwrap())
        .collect();
    assert_eq!(names, ["K", "K"]);
    assert_eq!(drawing["unresolved"], 1);
}

#[test]
fn dual_contacts_keep_both_ends_of_a_shared_designation() {
    let drawing = contacts(
        r#"
        <O17 A1261="s" A1263="0" A1262="22" A185=";7"/>
        <O17 A1261="s" A1263="0" A1262="393" A185=";"><S61x183 A1061="2">
          <S16x1062 A161="1"/><S16x1062 A161="2"/></S61x183></O17>"#,
    );
    assert_eq!(
        drawing["primitives"],
        json!([
            {"kind":"connection","name":"7","at":{"x":-1.0,"y":-2.0}},
            {"kind":"connection","name":"7","at":{"x":-1.0,"y":4.0}},
            {"kind":"connection","name":"","at":{"x":-1.0,"y":-2.0}},
            {"kind":"connection","name":"","at":{"x":-1.0,"y":4.0}}
        ])
    );
    assert_eq!(drawing["unresolved"], 0);
}

#[test]
fn macro_root_requires_the_format_suffix_and_window_type() {
    let source = MACRO.replace("TestPxfRoot", "SamplePxfRoot");
    let result = run(&macro_package(&source), 0);
    assert_eq!(result["macros"][0]["name"], "Sketch");
    for wrong in [
        source.replace("SamplePxfRoot", "SamplePxfRootExtra"),
        source.replace("WindowMacro", "Other"),
    ] {
        rejects(&macro_package(&wrong), 5, "invalid_macro");
    }
}

#[test]
fn macro_variant_requires_a_reference_point() {
    let missing = MACRO.replace(r#" ReferencePoint="3/4""#, "");
    rejects(&macro_package(&missing), 5, "invalid_macro");
    let malformed = MACRO.replace(r#"ReferencePoint="3/4""#, r#"ReferencePoint="3/""#);
    rejects(&macro_package(&malformed), 5, "invalid_macro");
}

#[test]
fn part_variants_share_assets_and_resolve_external_terminals() {
    let utf16: Vec<_> = "\u{feff}"
        .encode_utf16()
        .chain(PART.encode_utf16())
        .flat_map(u16::to_le_bytes)
        .collect();
    let bytes = seven_zip(&[
        ("manifest.xml", MANIFEST.as_bytes()),
        ("items/partxml/part.xml", &utf16),
        ("items/partxml/terminals.xml", POINTS.as_bytes()),
        ("items/picture/a.png", b"abc"),
        ("items/macro/A/sketch.ema", MACRO.as_bytes()),
    ]);
    let result = run(&bytes, 0);
    let first = &result["parts"][0];
    assert_eq!(first["manufacturer"], "Test");
    assert_eq!(first["orderNumber"], "o");
    assert_eq!(first["typeNumber"], "t");
    assert_eq!(
        first["descriptions"],
        json!({"cs-CZ":"Žlutý; popis","en-US":"Yellow"})
    );
    assert_eq!(first["widthMm"], 20.5);
    assert_eq!(result["parts"][1]["widthMm"], 15.0);
    assert_eq!(
        first["connections"],
        json!([
            {"name":"X.1","position":[2.0,40.0,4.0],"direction":[0.0,-1.0,0.0]},
            {"name":"X.2","position":null,"direction":null}
        ])
    );
    assert_eq!(
        result["pictures"],
        json!([{"path":"items/picture/a.png","dataBase64":"YWJj"}])
    );
    assert_eq!(
        result["missingAssets"],
        json!(["items/picture/missing.jpg"])
    );
    assert_eq!(result["parts"][1]["macros"][0], result["macros"][0]["path"]);
    assert_eq!(result["macros"].as_array().unwrap().len(), 1);
    let prims = &result["macros"][0]["variants"][0]["primitives"];
    assert_eq!(prims.as_array().unwrap().len(), 4);
    assert_eq!(
        prims[0],
        json!({"kind":"line","from":{"x":1.0,"y":-1.0},"to":{"x":1.0,"y":-3.0}})
    );
    assert_eq!(prims[1]["axisY"], json!({"x":-1.5,"y":0.0}));
    assert_eq!(prims[1]["sweep"], std::f64::consts::TAU);
    assert_eq!(prims[2]["text"], "Label");
    assert_eq!(
        prims[3],
        json!({"kind":"connection","name":"X.1","at":{"x":0.0,"y":-4.0}})
    );
}

#[test]
fn empty_zip_is_valid_but_lacks_a_manifest() {
    let mut empty = ZipArchiveWriter::new(Vec::new()).finish().unwrap();
    rejects(&empty, 5, "missing_manifest");
    rejects(&empty[..4], 4, "invalid_archive");
    empty[8] = 1;
    empty[10] = 1;
    rejects(&empty, 4, "invalid_archive");
    rejects(&[], 4, "invalid_archive");
}

fn populated_zip() -> Vec<u8> {
    let mut archive = ZipArchiveWriter::new(Vec::new());
    for (name, mut body) in [
        ("manifest.xml", b"<manifest/>".as_slice()),
        ("items/partxml/part.xml", PART.as_bytes()),
    ] {
        let (mut entry, config) = archive.new_file(name).start().unwrap();
        let mut writer = config.wrap(&mut entry);
        io::copy(&mut body, &mut writer).unwrap();
        let (_, descriptor) = writer.finish().unwrap();
        entry.finish(descriptor).unwrap();
    }
    archive.finish().unwrap()
}

fn zip64(classic: &[u8]) -> Vec<u8> {
    let (body, footer) = classic.split_last_chunk::<22>().unwrap();
    let mut bytes = body.to_vec();
    bytes.extend(b"PK\x06\x06");
    bytes.extend(44_u64.to_le_bytes());
    bytes.extend([45, 0, 45, 0]);
    bytes.extend([0; 8]);
    for field in [8..10, 10..12, 12..16, 16..20] {
        let mut value = [0; 8];
        value[..field.len()].copy_from_slice(&footer[field]);
        bytes.extend(value);
    }
    bytes.extend(b"PK\x06\x07");
    bytes.extend([0; 4]);
    bytes.extend((body.len() as u64).to_le_bytes());
    bytes.extend(1_u32.to_le_bytes());
    bytes.extend(footer);
    bytes
}

fn empty_zip64() -> Vec<u8> {
    zip64(&ZipArchiveWriter::new(Vec::new()).finish().unwrap())
}

fn with_comment(original: &[u8], comment: &[u8]) -> Vec<u8> {
    let mut bytes = original[..original.len() - 2].to_vec();
    bytes.extend(u16::try_from(comment.len()).unwrap().to_le_bytes());
    bytes.extend(comment);
    bytes
}

#[test]
fn zip_comments_can_contain_directory_end_signatures() {
    let empty = ZipArchiveWriter::new(Vec::new()).finish().unwrap();
    let full = populated_zip();
    for original in [&empty, &empty_zip64(), &full] {
        for comment in [
            b"note PK\x05\x06 tail".to_vec(),
            empty.clone(),
            full[full.len() - 22..].to_vec(),
            [empty.as_slice(), b"PK\x05\x06"].concat(),
            [b"PK\x05\x06".repeat(16383), vec![0; 3]].concat(),
        ] {
            let bytes = with_comment(original, &comment);
            if original == &full {
                assert_eq!(run(&bytes, 0)["parts"][0]["number"], "Demo");
            } else {
                rejects(&bytes, 5, "missing_manifest");
            }
        }
        let mut too_long = original.clone();
        too_long.push(0);
        rejects(&too_long, 4, "invalid_archive");
    }
}

#[test]
fn zip64_locator_and_copied_footer_in_a_comment_are_not_a_directory() {
    let classic = populated_zip();
    let mut extended = zip64(&classic);
    let footer = extended.len() - 22;
    extended[footer + 8..footer + 20].fill(0xff);
    let mut comment = b"PK\x06\x07".to_vec();
    comment.extend([0; 12]);
    comment.extend(1_u32.to_le_bytes());
    comment.extend(&classic[classic.len() - 22..]);
    for original in [&classic, &extended] {
        for data in [
            original.clone(),
            with_comment(original, &comment),
            with_comment(original, &vec![0; 65535]),
        ] {
            assert_eq!(run(&data, 0)["parts"][0]["number"], "Demo");
        }
    }
}

#[test]
fn zip64_must_match_the_actual_directory() {
    let classic = populated_zip();
    let start = classic.len() - 22;
    let mut extended = zip64(&classic);
    assert_eq!(run(&extended, 0)["parts"][0]["number"], "Demo");
    extended[start + 84..start + 96].fill(0xff);
    let mut short = extended.clone();
    short[start + 40] -= 1;
    rejects(&short, 4, "invalid_archive");
    for field in [4, 16, 20, 24, 32, 40, 48, 60, 64, 72] {
        let mut broken = extended.clone();
        broken[start + field] ^= 1;
        rejects(&broken, 4, "invalid_archive");
    }
    extended[start + 24] = 1;
    extended[start + 32] = 1;
    rejects(&extended, 4, "invalid_archive");
}

#[test]
fn zip_rejects_competing_directories_and_incorrect_counts() {
    let mut classic = populated_zip();
    let (body, end) = classic.split_last_chunk::<22>().unwrap();
    let offset = u32::from_le_bytes(end[16..20].try_into().unwrap()) as usize;
    let mut comment = body[offset..].to_vec();
    let mut second = *end;
    second[16..20].copy_from_slice(&(classic.len() as u32).to_le_bytes());
    comment.extend(second);
    rejects(&with_comment(&classic, &comment), 4, "invalid_archive");
    let start = body.len();
    comment.insert(body.len() - offset, 0);
    let footer = comment.len() - 22;
    comment[footer + 12..footer + 16].copy_from_slice(&(footer as u32).to_le_bytes());
    assert_eq!(
        run(&with_comment(&classic, &comment), 0)["parts"][0]["number"],
        "Demo"
    );
    classic[start + 8] = 1;
    classic[start + 10] = 1;
    rejects(&classic, 4, "invalid_archive");
}

#[test]
fn empty_zip64_has_its_directory_end_at_offset_zero() {
    let mut bytes = empty_zip64();
    rejects(&bytes, 5, "missing_manifest");
    bytes[84..96].fill(0xff);
    rejects(&bytes, 5, "missing_manifest");
    bytes[4] = 45;
    rejects(&bytes, 4, "invalid_archive");
}

#[test]
fn empty_zip64_must_agree_with_every_classic_directory_field() {
    let mut bytes = empty_zip64();
    let end = bytes.len() - 22;
    for field in [4..6, 6..8, 8..10, 10..12, 12..16, 16..20] {
        let range = end + field.start..end + field.end;
        bytes[range.start] = 1;
        rejects(&bytes, 4, "invalid_archive");
        bytes[range.start] = 0xff;
        rejects(&bytes, 4, "invalid_archive");
        bytes[range.clone()].fill(0xff);
        rejects(&bytes, 5, "missing_manifest");
        bytes[range].fill(0);
    }
}

#[test]
fn rejects_broken_archives_and_missing_manifest() {
    rejects(b"7z\xbc\xaf\x27\x1c", 4, "invalid_archive");
    rejects(b"PK\x03\x04", 4, "invalid_archive");
    rejects(&zip("part.xml", PART.as_bytes()), 5, "missing_manifest");
}

#[test]
fn rejects_invalid_xml_and_external_entities() {
    for s in [
        "<manifest>",
        r#"<!DOCTYPE manifest [<!ENTITY x SYSTEM "file:///missing">]><manifest>&x;</manifest>"#,
    ] {
        rejects(&zip("manifest.xml", s.as_bytes()), 5, "invalid_xml");
    }
    rejects(
        &seven_zip(&[
            ("manifest.xml", b"<manifest/>"),
            ("items/partxml/p.xml", b"<part></bad>"),
        ]),
        5,
        "invalid_xml",
    );
}

#[test]
fn rejects_compressed_bomb() {
    let bytes = zip("large", io::repeat(0).take((32 << 20) + 1));
    assert!(bytes.len() < 1 << 20);
    rejects(&bytes, 6, "limit_exceeded");
}

#[test]
fn rejects_untrusted_names_and_locators() {
    for name in [
        "../escape",
        "a\\..\\b",
        "/abs",
        "C:\\file",
        "\\\\server\\share",
    ] {
        rejects(&seven_zip(&[(name, b"x")]), 4, "unsafe_path");
    }
    rejects(
        &zip(
            "manifest.xml",
            MANIFEST.replace("a.png", "..\\outside").as_bytes(),
        ),
        4,
        "unsafe_path",
    );
}

#[test]
fn limits_nested_xml_and_cyclic_drawings() {
    let deep = format!("{}{}", "<n>".repeat(65), "</n>".repeat(65));
    rejects(&zip("manifest.xml", deep.as_bytes()), 6, "limit_exceeded");
    let cycle = MACRO.replace(r#"<S31x5 A532="2/0"/>"#, r#"<O144 R9="d"/>"#);
    rejects(
        &seven_zip(&[
            ("manifest.xml", MANIFEST.as_bytes()),
            ("items/partxml/part.xml", PART.as_bytes()),
            ("items/macro/a/sketch.ema", cycle.as_bytes()),
        ]),
        6,
        "limit_exceeded",
    );
}

#[test]
fn rejects_duplicate_paths_excessive_depth_and_entry_count() {
    rejects(
        &seven_zip(&[("a/b", b"one"), ("A\\B", b"two")]),
        4,
        "invalid_archive",
    );
    rejects(
        &zip(&("a/".repeat(16) + "x"), &b"x"[..]),
        6,
        "limit_exceeded",
    );
    let mut archive = ZipArchiveWriter::new(Vec::new());
    for i in 0..4097 {
        let (mut entry, config) = archive.new_file(format!("f{i}")).start().unwrap();
        let (_, descriptor) = config.wrap(&mut entry).finish().unwrap();
        entry.finish(descriptor).unwrap();
    }
    rejects(&archive.finish().unwrap(), 6, "limit_exceeded");
}

#[test]
fn rejects_inconsistent_zip_sizes() {
    let mut data = zip("manifest.xml", MANIFEST.as_bytes());
    let central = data.windows(4).position(|w| w == b"PK\x01\x02").unwrap();
    data[central + 24..central + 28].copy_from_slice(&1u32.to_le_bytes());
    rejects(&data, 4, "invalid_archive");
}

#[test]
fn reports_missing_parts_and_invalid_macro_structure() {
    rejects(&zip("manifest.xml", &b"<manifest/>"[..]), 5, "no_parts");
    rejects(
        &seven_zip(&[
            ("manifest.xml", MANIFEST.as_bytes()),
            ("items/partxml/part.xml", PART.as_bytes()),
            ("items/macro/a/sketch.ema", b"<wrong/>"),
        ]),
        5,
        "invalid_macro",
    );
}
