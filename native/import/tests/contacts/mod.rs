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
    #[derive(Clone, Copy, PartialEq)]
    enum Rule {
        Reject,
        Zero,
        One,
        NamedPair,
        Pair,
        Outer,
    }
    use Rule::*;

    #[rustfmt::skip]
    let rows = [
        ("",  "",  [Reject, One,    NamedPair, Pair,   Outer]),
        ("",  "0", [Reject, One,    Reject,    Reject, Outer]),
        ("",  "1", [One,    One,    Reject,    Reject, Reject]),
        ("",  "2", [Reject, Reject, Pair,      Pair,   Outer]),
        ("",  "3", [Reject, Reject, Reject,    Reject, Reject]),
        ("0", "",  [Zero,   One,    Reject,    Reject, Outer]),
        ("0", "0", [Zero,   One,    Reject,    Reject, Outer]),
        ("0", "1", [One,    One,    Reject,    Reject, Reject]),
        ("0", "2", [Reject, Reject, Reject,    Reject, Reject]),
        ("0", "3", [Reject, Reject, Reject,    Reject, Reject]),
        ("1", "",  [One,    One,    NamedPair, Pair,   Outer]),
        ("1", "0", [One,    One,    Reject,    Reject, Reject]),
        ("1", "1", [One,    One,    Reject,    Reject, Reject]),
        ("1", "2", [Reject, Reject, Reject,    Reject, Reject]),
        ("1", "3", [Reject, Reject, Reject,    Reject, Reject]),
        ("2", "",  [Reject, Reject, Pair,      Pair,   Outer]),
        ("2", "0", [Reject, Reject, Reject,    Reject, Reject]),
        ("2", "1", [Reject, Reject, Reject,    Reject, Reject]),
        ("2", "2", [Reject, Reject, Pair,      Pair,   Outer]),
        ("2", "3", [Reject, Reject, Reject,    Reject, Reject]),
        ("3", "",  [Reject, Reject, Reject,    Reject, Reject]),
        ("3", "0", [Reject, Reject, Reject,    Reject, Reject]),
        ("3", "1", [Reject, Reject, Reject,    Reject, Reject]),
        ("3", "2", [Reject, Reject, Reject,    Reject, Reject]),
        ("3", "3", [Reject, Reject, Reject,    Reject, Reject]),
    ];
    for (primary, alternative, [single, single_slot, dual, dual_slots, plug]) in rows {
        let mut cases = Vec::new();
        for slots in [
            "", "1", "2", "12", "21", "11", "22", "13", "123", "-", "1-", "n",
        ] {
            let one = match slots {
                "" => single,
                "1" => single_slot,
                _ => Reject,
            };
            let pair = match slots {
                "" => dual,
                "12" | "21" => dual_slots,
                _ => Reject,
            };
            let outer = matches!(slots, "11" | "12" | "21") && plug == Outer;
            let mut add = |code, label, expected| {
                cases.push((contact(code, primary, alternative, slots, label), expected));
            };
            for code in ["17", "300", "1302"] {
                let (named, unnamed) = match (code, one) {
                    ("17", One) => (SINGLE, Some(&[("", -1., -2.)][..])),
                    (_, One) => (ORIGIN, Some(&[("", -1., 2.)][..])),
                    ("17", Zero) => (UNKNOWN, EMPTY),
                    _ => (UNKNOWN, UNKNOWN),
                };
                add(code, "K", named);
                add(code, "", unnamed);
                add(code, "K;K", UNKNOWN);
            }
            for code in ["22", "393"] {
                let named = if matches!(pair, Pair | NamedPair) {
                    DUAL
                } else {
                    UNKNOWN
                };
                for label in ["K;K", "K;", " ; K "] {
                    add(code, label, named);
                }
                add(
                    code,
                    ";",
                    if pair == Pair {
                        Some(&[("", -1., -2.), ("", -1., 4.)])
                    } else {
                        UNKNOWN
                    },
                );
                for label in ["", "K", "K;L", "K;K;K"] {
                    add(code, label, UNKNOWN);
                }
            }
            for label in ["K;Ki", "Ki;K"] {
                add("1400", label, if outer { ORIGIN } else { UNKNOWN });
            }
            add("1400", "K;L", UNKNOWN);
        }
        check(1, &cases);
    }
}

#[test]
fn contact_codes_labels_and_positions() {
    let mut cases = vec![
        (contact("22", "1", "", "12", "L1;L1"), Some(&[("L1", -1., -2.), ("L1", -1., 4.)][..])),
        (contact("393", "1", "", "12", "1;"), Some(&[("1", -1., -2.), ("1", -1., 4.)][..])),
        (r#"<O17 A1261="SPECIAL" A1262="17"><S61x183 A1061="0" A1063="2"/></O17>"#.into(), UNKNOWN),
        (r#"<O17 A1261="SPECIAL" A1262="14"><S61x183 A1061="0"/></O17>"#.into(), EMPTY),
        (r#"<O17 A1261="SPECIAL" A1262="17" A185="K"/>"#.into(), UNKNOWN),
        (r#"<O17 A1261="SPECIAL" A1262="22" A185="K;K"/>"#.into(), DUAL),
        (r#"<O17 A1261="SPECIAL" A1262="17" A185="K"><S61x183 A1061="1"/><S61x183 A1061="1"/></O17>"#.into(), UNKNOWN),
        (r#"<O17 A1261="IEC_symbol" A1381="200"><S61x183 A1061="0"/></O17>"#.into(), UNKNOWN),
        (r#"<O17 A185="K"/>"#.into(), ORIGIN),
        ("<O17/>".into(), UNKNOWN),
        (contact("17", "n", "", "1", "K"), UNKNOWN),
        (contact("17", "0", "n", "", ""), UNKNOWN),
        (contact("22", "2", "n", "12", "K;K"), UNKNOWN),
        (contact("999", "0", "", "", ""), UNKNOWN),
        (contact("999", "1", "", "", "K"), UNKNOWN),
        (r#"<O17 A1261="SPECIAL" A1262="391" A194="J" A185="K"><P11 P20406="X"/><S61x183 A1061="1"/></O17>"#.into(), Some(&[("X.K", -1., -2.)][..])),
        (r#"<O17 A1261="SPECIAL" A1262="392" A194="K" A185="."><S61x183 A1061="1"/></O17>"#.into(), SINGLE),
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
