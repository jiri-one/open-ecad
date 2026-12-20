// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.

use super::{Budget, Drawing, Frame, Node, P, Primitive, Result, child, p};

fn axis(orientation: &str) -> Option<P> {
    Some(match orientation {
        "0" | "4" => p(0., 1.),
        "1" | "7" => p(-1., 0.),
        "2" | "6" => p(0., -1.),
        "3" | "5" => p(1., 0.),
        _ => return None,
    })
}

fn points<'a, 'input>(el: Node<'a, 'input>) -> impl Iterator<Item = Node<'a, 'input>> {
    child(el, "S61x183")
        .into_iter()
        .flat_map(|s| s.children())
        .filter(|n| n.tag_name().name() == "S16x1062")
        .take(3)
}

fn one_point(el: Node<'_, '_>) -> bool {
    let mut overrides = points(el);
    let first = overrides.next();
    overrides.next().is_none()
        && child(el, "S61x183").is_some_and(|s| {
            s.attribute("A1061") == Some("1")
                || s.attribute("A1063") == Some("1")
                || first.is_some_and(|p| p.attribute("A161") == Some("1"))
        })
}

fn no_point(el: Node<'_, '_>) -> bool {
    child(el, "S61x183").is_some_and(|s| {
        s.attribute("A1061") == Some("0")
            // A nonzero alternative count would otherwise vanish without a warning.
            && matches!(s.attribute("A1063"), None | Some("" | "0"))
            && points(el).next().is_none()
    }) && el.attribute("A185").unwrap_or("").trim().is_empty()
}

fn open_points(el: Node<'_, '_>) -> bool {
    let mut points = points(el);
    matches!((points.next(), points.next()), (Some(point), None) if point.attribute("A161") == Some("n"))
}

impl Drawing<'_, '_> {
    pub(super) fn connection(
        &mut self,
        el: Node<'_, '_>,
        f: Frame,
        budget: &mut Budget,
    ) -> Result<()> {
        let lib = el.attribute("A1261").unwrap_or("");
        let lib = self.libraries.get(lib).copied().unwrap_or(lib);
        let id = el.attribute("A1262").unwrap_or("");
        let variant = el.attribute("A1263").unwrap_or("");
        let pin = el.attribute("A185").unwrap_or("");
        if lib == "SPECIAL" && id == "5" && child(el, "S90x5").is_some() {
            return Ok(());
        }
        if lib == "SPECIAL" && id == "4" && child(el, "S31x5").is_some() {
            return Ok(());
        }
        if lib == "SPECIAL"
            && (id != "40" || self.variant.function_type == 4)
            && self.decode(el, f, id, variant, budget)?
        {
            return Ok(());
        }
        if lib == "IEC_symbol" && self.iec_point(el, f, budget)? {
            return Ok(());
        }
        if lib == "SPECIAL" && no_point(el) {
            return Ok(());
        }
        if lib == "SPECIAL"
            && matches!(id, "0" | "1" | "12")
            && (pin.is_empty() || open_points(el))
            && child(el, "S89x5").is_some()
        {
            return Ok(());
        }
        self.variant.unresolved += 1;
        Ok(())
    }

    fn decode(
        &mut self,
        el: Node<'_, '_>,
        f: Frame,
        id: &str,
        orientation: &str,
        budget: &mut Budget,
    ) -> Result<bool> {
        let Some(axis) = axis(orientation) else {
            return Ok(false);
        };
        let dual = matches!(id, "22" | "393");
        if !matches!(
            id,
            "13" | "17" | "20" | "34" | "35" | "37" | "22" | "40" | "391" | "392" | "393"
        ) {
            return Ok(false);
        }
        let raw = el.attribute("A185").unwrap_or("");
        let mut labels: Vec<_> = raw.split(';').take(3).map(str::trim).collect();
        let has_pins = if dual {
            let common = labels.iter().copied().find(|s| !s.is_empty()).unwrap_or("");
            let valid = labels.len() == 2
                && labels.iter().all(|s| s.is_empty() || *s == common)
                && (!common.is_empty() || points(el).count() == 2);
            if valid {
                labels.fill(common);
            }
            valid
        } else {
            labels.len() == 1 && one_point(el)
        };
        if !has_pins {
            return Ok(false);
        }
        let outer = if id == "40" { 8. } else { 4. };
        for (i, label) in labels.iter().enumerate() {
            let along = if i == 0 { outer } else { -2. };
            self.pin(el, f.at(axis * along), label, id == "40", budget)?;
        }
        Ok(true)
    }

    fn iec_point(&mut self, el: Node<'_, '_>, f: Frame, budget: &mut Budget) -> Result<bool> {
        if el.attribute("A1381") == Some("1400") {
            return self.iec_plug(el, f, budget);
        }
        if !matches!(el.attribute("A1381"), Some("300" | "1302")) || !one_point(el) {
            return Ok(false);
        }
        let raw = el.attribute("A185").unwrap_or("");
        if raw.contains(';') {
            return Ok(false);
        }
        self.pin(el, f.origin, raw.trim(), false, budget)?;
        Ok(true)
    }

    fn iec_plug(&mut self, el: Node<'_, '_>, f: Frame, budget: &mut Budget) -> Result<bool> {
        if el.attribute("A1263").and_then(axis).is_none() {
            return Ok(false);
        }
        let labels: Vec<_> = el
            .attribute("A185")
            .unwrap_or("")
            .split(';')
            .take(3)
            .map(str::trim)
            .collect();
        let [a, b] = labels[..] else { return Ok(false) };
        let outer = if a.strip_suffix('i') == Some(b) {
            b
        } else if b.strip_suffix('i') == Some(a) {
            a
        } else {
            return Ok(false);
        };
        if outer.is_empty() || points(el).count() != 2 {
            return Ok(false);
        }
        self.pin(el, f.origin, outer, false, budget)?;
        Ok(true)
    }

    fn pin(
        &mut self,
        el: Node<'_, '_>,
        at: P,
        label: &str,
        own_plug: bool,
        budget: &mut Budget,
    ) -> Result<()> {
        let plug = child(el, "P11")
            .and_then(|p| p.attribute("P20406"))
            .filter(|p| !p.trim().is_empty())
            .or_else(|| el.attribute("A194"))
            .unwrap_or("");
        budget.charge(96 + plug.len() + label.len())?;
        let name = if label == "." || (label.is_empty() && own_plug) {
            plug.to_owned()
        } else if plug.is_empty() || label.is_empty() {
            label.to_owned()
        } else {
            format!("{plug}.{label}")
        };
        self.variant.primitives.push(Primitive::Connection {
            at,
            name,
            label_side: None,
        });
        Ok(())
    }
}
