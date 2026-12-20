// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.

use super::{Budget, Drawing, Frame, Node, P, Primitive, Result, child, p};

#[derive(Clone, Copy, PartialEq)]
enum Count {
    Omitted,
    Zero,
    One,
    Two,
}

#[derive(Clone, Copy, PartialEq)]
enum Slots {
    Omitted,
    First,
    Pair,
    PlugSides,
}

struct Logic {
    primary: Count,
    alternative: Count,
    slots: Slots,
}

impl Logic {
    fn read(block: Option<Node<'_, '_>>) -> Option<Self> {
        let count = |key| match block.and_then(|s| s.attribute(key)) {
            None => Some(Count::Omitted),
            Some("0") => Some(Count::Zero),
            Some("1") => Some(Count::One),
            Some("2") => Some(Count::Two),
            _ => None,
        };
        let mut points = block
            .into_iter()
            .flat_map(|node| node.children())
            .filter(|n| n.tag_name().name() == "S16x1062");
        let slots = match (points.next(), points.next(), points.next()) {
            (None, None, None) => Slots::Omitted,
            (Some(p), None, None) if p.attribute("A161") == Some("1") => Slots::First,
            (Some(a), Some(b), None) => match (a.attribute("A161")?, b.attribute("A161")?) {
                ("1", "2") | ("2", "1") => Slots::Pair,
                ("1", "1") => Slots::PlugSides,
                _ => return None,
            },
            _ => return None,
        };
        Some(Self {
            primary: count("A1061")?,
            alternative: count("A1063")?,
            slots,
        })
    }

    fn no_point(&self) -> bool {
        self.primary == Count::Zero
            && matches!(self.alternative, Count::Omitted | Count::Zero)
            && self.slots == Slots::Omitted
    }

    fn single(&self) -> bool {
        self.primary != Count::Two
            && self.alternative != Count::Two
            && match self.slots {
                Slots::First => true,
                Slots::Omitted => self.primary == Count::One || self.alternative == Count::One,
                _ => false,
            }
    }

    fn dual_label<'a>(&self, raw: &'a str) -> Option<&'a str> {
        use Count::*;
        // A primary count of one can denote the shared name of two independent ends.
        let explicit_pair = match (self.primary, self.alternative) {
            (Omitted | One, Omitted) => self.slots == Slots::Pair,
            (Two, Omitted | Two) | (Omitted, Two) => true,
            _ => return None,
        };
        if !matches!(self.slots, Slots::Omitted | Slots::Pair) {
            return None;
        }
        let (a, b) = labels(raw)?;
        let name = if a.is_empty() { b } else { a };
        if (!b.is_empty() && name != b) || (name.is_empty() && !explicit_pair) {
            return None;
        }
        Some(name)
    }

    fn outer_label<'a>(&self, raw: &'a str) -> Option<&'a str> {
        use Count::*;
        // Both sides of an IEC plug can refer to slot 1. Only the outer side is wired.
        if !matches!(self.slots, Slots::Pair | Slots::PlugSides)
            || !matches!(
                (self.primary, self.alternative),
                (_, Omitted) | (Omitted | Zero, Zero) | (Omitted | Two, Two)
            )
        {
            return None;
        }
        let (a, b) = labels(raw)?;
        if !b.is_empty() && a.strip_suffix('i') == Some(b) {
            Some(b)
        } else if !a.is_empty() && b.strip_suffix('i') == Some(a) {
            Some(a)
        } else {
            None
        }
    }
}

fn labels(raw: &str) -> Option<(&str, &str)> {
    let (a, b) = raw.split_once(';')?;
    (!b.contains(';')).then_some((a.trim(), b.trim()))
}

fn axis(orientation: &str) -> Option<P> {
    Some(match orientation {
        "0" | "4" => p(0., 1.),
        "1" | "7" => p(-1., 0.),
        "2" | "6" => p(0., -1.),
        "3" | "5" => p(1., 0.),
        _ => return None,
    })
}

enum Pins<'a> {
    Empty,
    Single(&'a str, P),
    Pair(&'a str, P, P),
}

fn resolve<'a>(el: Node<'a, '_>, library: &str, function_type: u32, f: Frame) -> Option<Pins<'a>> {
    let mut blocks = el.children().filter(|n| n.tag_name().name() == "S61x183");
    let block = blocks.next();
    if blocks.next().is_some() {
        return None;
    }
    let logic = Logic::read(block)?;
    let raw = el.attribute("A185").unwrap_or("").trim();
    let id = el.attribute("A1262").unwrap_or("");
    let category = el.attribute("A1381").unwrap_or("");
    let single = !raw.contains(';') && logic.single();
    let direction = || axis(el.attribute("A1263").unwrap_or("0"));

    match (library, id) {
        ("SPECIAL", "22" | "393") => {
            let name = logic.dual_label(raw)?;
            let axis = direction()?;
            Some(Pins::Pair(name, f.at(axis * 4.), f.at(axis * -2.)))
        }
        ("SPECIAL", "40") if function_type != 4 => None,
        ("SPECIAL", "13" | "14" | "17" | "20" | "34" | "35" | "37" | "40" | "391" | "392") => {
            if raw.is_empty() && logic.no_point() {
                return Some(Pins::Empty);
            }
            if !single || id == "14" {
                return None;
            }
            let distance = if id == "40" { 8. } else { 4. };
            Some(Pins::Single(raw, f.at(direction()? * distance)))
        }
        ("IEC_symbol", _) if category == "1400" => {
            direction()?;
            Some(Pins::Single(logic.outer_label(raw)?, f.origin))
        }
        ("IEC_symbol", _) if matches!(category, "300" | "1302") && single => {
            Some(Pins::Single(raw, f.origin))
        }
        ("", "")
            if category.is_empty()
                && (single || (block.is_none() && !raw.is_empty() && !raw.contains(';'))) =>
        {
            Some(Pins::Single(raw, f.origin))
        }
        _ => None,
    }
}

impl Drawing<'_, '_> {
    pub(super) fn connection(
        &mut self,
        el: Node<'_, '_>,
        f: Frame,
        budget: &mut Budget,
    ) -> Result<()> {
        let library = el.attribute("A1261").unwrap_or("");
        let library = self.libraries.get(library).copied().unwrap_or(library);
        let (label, first, second) = match resolve(el, library, self.variant.function_type, f) {
            None => {
                self.variant.unresolved += 1;
                return Ok(());
            }
            Some(Pins::Empty) => return Ok(()),
            Some(Pins::Single(name, at)) => (name, at, None),
            Some(Pins::Pair(name, a, b)) => (name, a, Some(b)),
        };
        let plug = child(el, "P11")
            .and_then(|p| p.attribute("P20406"))
            .filter(|p| !p.trim().is_empty())
            .or_else(|| el.attribute("A194"))
            .unwrap_or("");
        let own_plug = library == "SPECIAL" && el.attribute("A1262") == Some("40");
        for at in [Some(first), second].into_iter().flatten() {
            budget.charge(96 + plug.len() + label.len())?;
            let name = if label == "." || (label.is_empty() && own_plug) {
                plug.to_owned()
            } else if plug.is_empty() || label.is_empty() {
                label.to_owned()
            } else {
                format!("{plug}.{label}")
            };
            self.variant
                .primitives
                .push(Primitive::Connection { at, name });
        }
        Ok(())
    }
}
