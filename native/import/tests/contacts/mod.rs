// SPDX-License-Identifier: GPL-3.0-or-later

use super::{macro_package, run};
use serde_json::json;
use std::fmt::Write;

type Pin = (&'static str, f64, f64);
type Expected = Option<&'static [Pin]>;

const UNKNOWN: Expected = None;
const EMPTY: Expected = Some(&[]);
const SINGLE: Expected = Some(&[("K", -1., -2.)]);
const DUAL: Expected = Some(&[("K", -1., -2.), ("K", -1., 4.)]);
const ORIGIN: Expected = Some(&[("K", -1., 2.)]);

// Each variant has its own unresolved counter, so one bad row cannot mask another.
fn check(function_type: u32, cases: &[(String, Expected)]) {
    let mut source = String::from(r#"<TestPxfRoot Type="WindowMacro">"#);
    for (index, (contact, _)) in cases.iter().enumerate() {
        write!(source, r#"<MacroVariant MacroFuncType="{function_type}" VariantId="{index}" ReferencePoint="1/2">{contact}</MacroVariant>"#).unwrap();
    }
    source.push_str("</TestPxfRoot>");
    let package = run(&macro_package(&source), 0);
    let variants = package["macros"][0]["variants"].as_array().unwrap();
    assert_eq!(variants.len(), cases.len());
    for (variant, (contact, expected)) in variants.iter().zip(cases) {
        let pins: Vec<_> = expected
            .unwrap_or_default()
            .iter()
            .map(|&(name, x, y)| json!({"kind":"connection","name":name,"at":{"x":x,"y":y}}))
            .collect();
        assert_eq!(
            variant["unresolved"],
            usize::from(expected.is_none()),
            "{contact}"
        );
        assert_eq!(variant["primitives"], json!(pins), "{contact}");
    }
}

fn contact(code: &str, primary: &str, alternative: &str, slots: &str, label: &str) -> String {
    let mut xml = match code {
        "300" | "1302" | "1400" => format!(r#"<O17 A1261="IEC_symbol" A1381="{code}""#),
        _ => format!(r#"<O17 A1261="SPECIAL" A1262="{code}""#),
    };
    write!(xml, r#" A1263="0" A185="{label}"><S61x183"#).unwrap();
    for (key, value) in [("A1061", primary), ("A1063", alternative)] {
        if !value.is_empty() {
            write!(xml, r#" {key}="{value}""#).unwrap();
        }
    }
    xml.push('>');
    for slot in slots.chars() {
        if slot == '-' {
            xml.push_str("<S16x1062/>");
        } else {
            write!(xml, r#"<S16x1062 A161="{slot}"/>"#).unwrap();
        }
    }
    xml.push_str("</S61x183></O17>");
    xml
}

#[test]
fn contact_decision_table() {
    const UNNAMED: Expected = Some(&[("", -1., -2.)]);
    const UNNAMED_ORIGIN: Expected = Some(&[("", -1., 2.)]);
    const UNNAMED_DUAL: Expected = Some(&[("", -1., -2.), ("", -1., 4.)]);
    #[derive(Clone, Copy)]
    enum Outcome {
        Other,
        One,
        Two,
        Zero,
    }
    use Outcome::*;

    // Freeze the independent reference outputs so changes to the decoder cannot change the oracle.
    const SLOTS: [&str; 12] = [
        "", "1", "2", "12", "21", "11", "22", "13", "123", "-", "1-", "n",
    ];
    const OTHER: [Outcome; 12] = [
        Other, One, Other, Two, Two, Two, Two, Two, Other, Other, Two, Other,
    ];
    const ONE: [Outcome; 12] = [One, One, One, Two, Two, Two, Two, Two, Other, One, Two, One];
    const ZERO: [Outcome; 12] = [
        Zero, One, Other, Two, Two, Two, Two, Two, Other, Other, Two, Other,
    ];
    #[rustfmt::skip]
    let counts = [
        ("",  [OTHER, OTHER, ONE, OTHER, OTHER]),
        ("0", [ZERO, ZERO, ONE, ZERO, ZERO]),
        ("1", [ONE, ONE, ONE, ONE, ONE]),
        ("2", [OTHER, OTHER, ONE, OTHER, OTHER]),
        ("3", [OTHER, OTHER, ONE, OTHER, OTHER]),
    ];
    #[rustfmt::skip]
    let labels = [
        ("17",   "K",      [UNKNOWN, SINGLE, UNKNOWN, UNKNOWN]),
        ("17",   "",       [UNKNOWN, UNNAMED, UNKNOWN, EMPTY]),
        ("17",   "K;K",    [UNKNOWN, UNKNOWN, UNKNOWN, UNKNOWN]),
        ("300",  "K",      [UNKNOWN, ORIGIN, UNKNOWN, UNKNOWN]),
        ("300",  "",       [UNKNOWN, UNNAMED_ORIGIN, UNKNOWN, UNKNOWN]),
        ("300",  "K;K",    [UNKNOWN, UNKNOWN, UNKNOWN, UNKNOWN]),
        ("1302", "K",      [UNKNOWN, ORIGIN, UNKNOWN, UNKNOWN]),
        ("1302", "",       [UNKNOWN, UNNAMED_ORIGIN, UNKNOWN, UNKNOWN]),
        ("1302", "K;K",    [UNKNOWN, UNKNOWN, UNKNOWN, UNKNOWN]),
        ("22",   "K;K",    [DUAL, DUAL, DUAL, DUAL]),
        ("22",   "K;",     [DUAL, DUAL, DUAL, DUAL]),
        ("22",   " ; K ",  [DUAL, DUAL, DUAL, DUAL]),
        ("22",   ";",      [UNKNOWN, UNKNOWN, UNNAMED_DUAL, UNKNOWN]),
        ("22",   "",       [UNKNOWN, UNKNOWN, UNKNOWN, EMPTY]),
        ("22",   "K",      [UNKNOWN, UNKNOWN, UNKNOWN, UNKNOWN]),
        ("22",   "K;L",    [UNKNOWN, UNKNOWN, UNKNOWN, UNKNOWN]),
        ("22",   "K;K;K",  [UNKNOWN, UNKNOWN, UNKNOWN, UNKNOWN]),
        ("393",  "K;K",    [DUAL, DUAL, DUAL, DUAL]),
        ("393",  "K;",     [DUAL, DUAL, DUAL, DUAL]),
        ("393",  " ; K ",  [DUAL, DUAL, DUAL, DUAL]),
        ("393",  ";",      [UNKNOWN, UNKNOWN, UNNAMED_DUAL, UNKNOWN]),
        ("393",  "",       [UNKNOWN, UNKNOWN, UNKNOWN, EMPTY]),
        ("393",  "K",      [UNKNOWN, UNKNOWN, UNKNOWN, UNKNOWN]),
        ("393",  "K;L",    [UNKNOWN, UNKNOWN, UNKNOWN, UNKNOWN]),
        ("393",  "K;K;K",  [UNKNOWN, UNKNOWN, UNKNOWN, UNKNOWN]),
        ("1400", "K;Ki",   [UNKNOWN, UNKNOWN, ORIGIN, UNKNOWN]),
        ("1400", "Ki;K",   [UNKNOWN, UNKNOWN, ORIGIN, UNKNOWN]),
        ("1400", "K;L",    [UNKNOWN, UNKNOWN, UNKNOWN, UNKNOWN]),
    ];
    let mut total = 0;
    let mut exceptions = 0;
    for (primary, columns) in counts {
        for (alternate, outcomes) in ["", "0", "1", "2", "3"].into_iter().zip(columns) {
            let mut cases = Vec::new();
            for (slots, outcome) in SLOTS.into_iter().zip(outcomes) {
                for (code, label, expected) in labels {
                    let mut pins = expected[outcome as usize];
                    if pins == EMPTY && matches!(alternate, "2" | "3") {
                        // The reference would silently discard a nonzero alternative count.
                        pins = UNKNOWN;
                        exceptions += 1;
                    }
                    cases.push((contact(code, primary, alternate, slots, label), pins));
                }
            }
            total += cases.len();
            check(1, &cases);
        }
    }
    assert_eq!((total, exceptions), (8400, 6));
}

#[test]
fn contact_regressions() {
    check(
        1,
        &[
            (contact("17", "1", "", "-", "K"), SINGLE),
            (contact("300", "1", "", "-", "K"), ORIGIN),
            (contact("393", "", "2", "", ";"), UNKNOWN),
            (contact("22", "2", "", "", ";"), UNKNOWN),
            (contact("22", "", "2", "", "K;K"), DUAL),
            (contact("22", "1", "0", "12", "K;K"), DUAL),
            (contact("999", "0", "0", "", ""), EMPTY),
            (contact("17", "0", "2", "", ""), UNKNOWN),
        ],
    );
}

#[test]
fn contact_codes_labels_and_positions() {
    let mut cases = vec![
        (contact("22", "1", "", "12", "L1;L1"), Some(&[("L1", -1., -2.), ("L1", -1., 4.)][..])),
        (contact("393", "1", "", "12", "1;"), Some(&[("1", -1., -2.), ("1", -1., 4.)][..])),
        (r#"<O17 A1261="SPECIAL" A1262="17"><S61x183 A1061="0" A1063="2"/></O17>"#.into(), UNKNOWN),
        (r#"<O17 A1261="SPECIAL" A1262="14"><S61x183 A1061="0"/></O17>"#.into(), EMPTY),
        (r#"<O17 A1261="SPECIAL" A1262="17" A185="K"/>"#.into(), UNKNOWN),
        (r#"<O17 A1261="SPECIAL" A1262="22" A185="K;K"/>"#.into(), UNKNOWN),
        (r#"<O17 A1261="SPECIAL" A1262="22" A1263="0" A185="K;K"/>"#.into(), DUAL),
        (r#"<O17 A1261="SPECIAL" A1262="17" A1263="0" A406="1" A185="K"><S61x183 A1061="1"/><S61x183 A1061="2"/></O17>"#.into(), SINGLE),
        (r#"<O17 A1261="IEC_symbol" A1381="200"><S61x183 A1061="0"/></O17>"#.into(), UNKNOWN),
        (r#"<O17 A185="K"/>"#.into(), UNKNOWN),
        ("<O17/>".into(), UNKNOWN),
        (contact("17", "n", "", "1", "K"), SINGLE),
        (contact("17", "0", "n", "", ""), UNKNOWN),
        (contact("22", "2", "n", "12", "K;K"), DUAL),
        (contact("999", "0", "", "", ""), EMPTY),
        (contact("999", "1", "", "", "K"), UNKNOWN),
        (r#"<O17 A1261="SPECIAL" A1262="391" A1263="0" A194="J" A185="K"><P11 P20406="X"/><S61x183 A1061="1"/></O17>"#.into(), Some(&[("X.K", -1., -2.)][..])),
        (r#"<O17 A1261="SPECIAL" A1262="392" A1263="0" A194="K" A185="."><S61x183 A1061="1"/></O17>"#.into(), SINGLE),
        (r#"<O17 A1261="SPECIAL" A1262="13" A1263="7" A185="K"><S61x183 A1061="0" A1063="1"><S16x1062 A161="1"/></S61x183></O17>"#.into(), Some(&[("K", -5., 2.)][..])),
        (contact("1400", "0", "", "11", "2:1i;2:1"), Some(&[("2:1", -1., 2.)][..])),
    ];
    for code in ["13", "17", "20", "34", "35", "37", "391", "392"] {
        cases.push((contact(code, "1", "", "", "K"), SINGLE));
    }
    check(1, &cases);
}

#[test]
fn contact_orientations() {
    let cases: Vec<_> = [
        ("0", DUAL),
        ("4", DUAL),
        ("1", Some(&[("K", -5., 2.), ("K", 1., 2.)][..])),
        ("7", Some(&[("K", -5., 2.), ("K", 1., 2.)][..])),
        ("2", Some(&[("K", -1., 6.), ("K", -1., 0.)][..])),
        ("6", Some(&[("K", -1., 6.), ("K", -1., 0.)][..])),
        ("3", Some(&[("K", 3., 2.), ("K", -3., 2.)][..])),
        ("5", Some(&[("K", 3., 2.), ("K", -3., 2.)][..])),
        ("8", UNKNOWN),
    ]
    .into_iter()
    .map(|(orientation, expected)| {
        let contact = contact("22", "1", "", "12", "K;K")
            .replace(r#"A1263="0""#, &format!(r#"A1263="{orientation}""#));
        (contact, expected)
    })
    .collect();
    check(1, &cases);
}

#[test]
fn plug_contact_requires_the_overview_representation() {
    let source = r#"<O17 A1261="SPECIAL" A1262="40" A1263="0" A194="J1">
       <S61x183 A1061="1"/><S40x1201 A762="10/6"/></O17>"#;
    for view in [1, 2, 4, 6] {
        let expected: Expected = if view == 4 {
            Some(&[("J1", 9., -12.)])
        } else {
            UNKNOWN
        };
        check(view, &[(source.into(), expected)]);
    }
}

#[test]
fn pin_fields_belong_to_their_own_contact() {
    let drawing = super::contacts(
        r#"
        <O17 A1261="s" A1262="17" A1263="0" A185="K">
          <S61x183 A1061="1"/><S53x5 A771="20036" A501="1/2"/>
        </O17>
        <O17 A1261="s" A1262="17" A1263="1" A185="L">
          <S61x183 A1061="1"/><S53x5 A771="20038" A501="-3/1"/>
          <S53x5 A771="20028" A772="1" A501="1/3"/>
        </O17>
        <O17 A1261="s" A1262="22" A1263="0" A185="M;M">
          <S40x1201 A762="3/4"><S39x761 A751="0" A752="1" A753="-1" A754="0"/></S40x1201>
          <P11 P20036="duplicate" P20038="duplicate" P20028_1="duplicate"/>
          <S53x5 A771="20036" A501="1/2"/>
          <S53x5 A771="20036" A501="0/-1" A406="1"/>
          <S53x5 A771="20038" A501="2/0"/><S53x5 A771="20028" A772="1" A501="2/0"/>
        </O17>"#,
    );
    assert_eq!(drawing["unresolved"], 0);
    assert_eq!(
        drawing["primitives"],
        json!([
            {"kind":"connection","name":"K","at":{"x":-1.0,"y":-2.0},"labelSide":"above"},
            {"kind":"connection","name":"L","at":{"x":-5.0,"y":2.0}},
            {"kind":"connection","name":"M","at":{"x":-2.0,"y":-2.0},"labelSide":"left"},
            {"kind":"connection","name":"M","at":{"x":4.0,"y":-2.0},"labelSide":"left"}
        ])
    );
}

#[test]
fn pin_field_positions_use_the_dominant_axis() {
    for (pos, side) in [
        ("1/1", Some("right")),
        ("-1/1", Some("left")),
        ("1/-2", Some("below")),
        ("0/0.01", Some("above")),
        ("0.009/-0.009", None),
        ("bad", None),
    ] {
        let drawing = super::contacts(&format!(
            r#"
            <O17 A1261="i" A1381="300" A185="K">
              <S61x183 A1061="1"/><S53x5 A771="20036" A501="{pos}"/>
            </O17>"#
        ));
        assert_eq!(drawing["unresolved"], 0, "{pos}");
        let objects = drawing["primitives"].as_array().unwrap();
        assert_eq!(objects.len(), 1);
        assert_eq!(
            objects[0].get("labelSide"),
            side.map(|s| json!(s)).as_ref(),
            "{pos}"
        );
    }
}

#[test]
fn pin_fields_without_own_pins_keep_their_text() {
    let drawing = super::contacts(
        r#"
        <O17 A1261="s" A1262="17" A1263="0" A185="K"><S61x183 A1061="1"/></O17>
        <O17 A1261="s" A1262="14"><S61x183 A1061="0"/>
          <P11 P20036="A" P20038="B" P20028_1="C"/>
          <S53x5 A771="20036" A501="1/2"/><S53x5 A771="20038" A501="2/2"/>
          <S53x5 A771="20028" A772="1" A501="3/2"/>
        </O17>
        <O26 A185="D;E"><S53x5 A771="20038" A501="4/2"/>
          <S53x5 A771="20028" A772="2" A501="5/2"/>
        </O26>"#,
    );
    assert_eq!(drawing["unresolved"], 0);
    let objects = drawing["primitives"].as_array().unwrap();
    assert_eq!(
        objects[0],
        json!({"kind":"connection","name":"K","at":{"x":-1.0,"y":-2.0}})
    );
    assert_eq!(objects.len(), 6);
    for (i, text) in ["A", "B", "C", "D\nE", "E"].into_iter().enumerate() {
        let object = &objects[i + 1];
        assert_eq!(object["kind"], "text");
        assert_eq!(object["text"], text);
        assert_eq!(object["at"], json!({"x":i as f64,"y":0.0}));
    }
}

#[test]
fn pin_fields_without_pins_or_values_are_unresolved() {
    for id in ["20036", "20038", "20028"] {
        let drawing = super::contacts(&format!(
            r#"<O17 A1261="s" A1262="14">
            <S61x183 A1061="0"/><S53x5 A771="{id}" A501="1/2"/></O17>"#
        ));
        assert_eq!(drawing["unresolved"], 1, "{id}");
        assert_eq!(drawing["primitives"], json!([]));
    }
}
