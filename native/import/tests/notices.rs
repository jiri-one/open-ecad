// SPDX-License-Identifier: GPL-3.0-or-later

#[test]
fn parts_reader_notice_identifies_the_source_file() {
    let identifies_reader = |text: &str| {
        text.lines().any(|row| {
            row.contains("`parts_xml.rs`")
                && row.contains("crates/openecraft-parts/src/")
                && row.contains("7430505c8a45633c830f584e417322f8a37f1ef7")
        })
    };
    assert!(!identifies_reader(
        "| `parts_xml.rs` | `crates/openecraft-parts/src/` |"
    ));
    assert!(identifies_reader(include_str!(
        "../../../THIRD_PARTY_NOTICES.md"
    )));
}
