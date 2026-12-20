// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.

mod contact;

use crate::{
    Budget, Error, Result,
    parts_xml::language_text,
    xml::{self, child},
};
use roxmltree::Node;
use serde::Serialize;
use std::{
    collections::{BTreeMap, BTreeSet},
    f64::consts::TAU,
    ops::{Add, Mul},
};

#[derive(Serialize)]
pub struct Macro {
    path: String,
    name: String,
    variants: Vec<Variant>,
}

#[derive(Serialize, Default)]
#[serde(rename_all = "camelCase")]
struct Variant {
    function_type: u32,
    id: u32,
    description: String,
    primitives: Vec<Primitive>,
    unresolved: usize,
}

#[derive(Serialize)]
#[serde(
    tag = "kind",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
enum Primitive {
    Line {
        from: P,
        to: P,
    },
    Arc {
        center: P,
        axis_x: P,
        axis_y: P,
        start: f64,
        sweep: f64,
    },
    Text {
        at: P,
        text: String,
        size: f64,
        angle: f64,
        alignment: u8,
    },
    Connection {
        at: P,
        name: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        label_side: Option<LabelSide>,
    },
}

#[derive(Clone, Copy, Serialize)]
#[serde(rename_all = "camelCase")]
enum LabelSide {
    Left,
    Right,
    Above,
    Below,
}

#[derive(Serialize, Clone, Copy, Default)]
struct P {
    x: f64,
    y: f64,
}

fn p(x: f64, y: f64) -> P {
    P { x, y }
}

impl Add for P {
    type Output = P;
    fn add(self, b: P) -> P {
        p(self.x + b.x, self.y + b.y)
    }
}

impl Mul<f64> for P {
    type Output = P;
    fn mul(self, k: f64) -> P {
        p(self.x * k, self.y * k)
    }
}

fn number(s: &str) -> Option<f64> {
    s.parse::<f64>()
        .ok()
        .filter(|n| n.is_finite() && n.abs() <= 1_000_000.)
}

fn xy(s: &str) -> Option<P> {
    let mut v = s.split('/');
    Some(p(number(v.next()?)?, number(v.next()?)?))
}

fn display_text(raw: &str) -> String {
    if raw.contains('@')
        && raw.split(';').filter(|s| !s.trim().is_empty()).all(|s| {
            s.trim().split_once('@').is_some_and(|(code, text)| {
                code.len() == 5 && code.as_bytes()[2] == b'_' && text.trim().is_empty()
            })
        })
    {
        return String::new();
    }
    // Some PXF exports store the English drawing labels in the language-neutral slot.
    if raw.contains("??_??@") && !raw.contains("en_US@") && !raw.contains("en_GB@") {
        let neutral = raw.replace("??_??@", "en_US@");
        return language_text(&neutral);
    }
    language_text(raw)
}

#[derive(Clone, Copy)]
struct Frame {
    origin: P,
    x: P,
    y: P,
}

impl Frame {
    fn at(self, q: P) -> P {
        self.origin + self.x * q.x + self.y * q.y
    }

    fn local(self, el: Node<'_, '_>) -> Option<Self> {
        let Some(t) = child(el, "S40x1201") else {
            return Some(self);
        };
        let origin = self.at(match t.attribute("A762") {
            Some(value) => xy(value)?,
            None => P::default(),
        });
        let Some(m) = child(t, "S39x761") else {
            return Some(Self { origin, ..self });
        };
        let n = |k| number(m.attribute(k)?);
        Some(Self {
            origin,
            x: self.x * n("A751")? + self.y * n("A752")?,
            y: self.x * n("A753")? + self.y * n("A754")?,
        })
    }
}

impl Frame {
    fn vector(self, v: P) -> P {
        self.x * v.x + self.y * v.y
    }

    fn checked(self) -> Result<Self> {
        if [self.origin, self.x, self.y]
            .iter()
            .all(|v| v.x.abs() <= 1e9 && v.y.abs() <= 1e9)
        {
            Ok(self)
        } else {
            Err(Error::InvalidMacro)
        }
    }
}

struct Drawing<'a, 'input> {
    definitions: BTreeMap<&'a str, Node<'a, 'input>>,
    libraries: BTreeMap<&'a str, &'a str>,
    variant: Variant,
}

fn is_pin_field(el: Node<'_, '_>) -> bool {
    el.tag_name().name() == "S53x5"
        && matches!(el.attribute("A771"), Some("20036" | "20038" | "20028"))
}

fn label_side(field: Node<'_, '_>, f: Frame) -> Option<LabelSide> {
    if field.attribute("A406") == Some("1") || field.attribute("A771") != Some("20036") {
        return None;
    }
    let d = f.vector(xy(field.attribute("A501")?)?);
    if d.x.abs() < 0.01 && d.y.abs() < 0.01 {
        return None;
    }
    Some(if d.x.abs() >= d.y.abs() {
        if d.x > 0. {
            LabelSide::Right
        } else {
            LabelSide::Left
        }
    } else if d.y > 0. {
        LabelSide::Below
    } else {
        LabelSide::Above
    })
}

fn stored_property<'a>(field: Node<'a, '_>) -> Option<&'a str> {
    let id = field.attribute("A771")?;
    let sub = field.attribute("A772").unwrap_or("0");
    let key = if sub == "0" {
        format!("P{id}")
    } else {
        format!("P{id}_{sub}")
    };
    child(field.parent_element()?, "P11")?.attribute(key.as_str())
}

fn charge_node(el: Node<'_, '_>, depth: usize, budget: &mut Budget) -> Result<()> {
    if depth > 64 {
        return Err(Error::LimitExceeded);
    }
    budget.charge(96)?;
    for attr in el.attributes() {
        budget.charge(attr.value().len())?;
    }
    Ok(())
}

impl Drawing<'_, '_> {
    fn walk(
        &mut self,
        el: Node<'_, '_>,
        frame: Frame,
        depth: usize,
        budget: &mut Budget,
    ) -> Result<()> {
        charge_node(el, depth, budget)?;
        let tag = el.tag_name().name();
        let f = frame.local(el).ok_or(Error::InvalidMacro)?.checked()?;
        let pins = match tag {
            "O5" | "ESymLib" | "O76" | "O6" | "O14" | "ExternalFile" | "S40x1201" | "S61x183" => {
                return Ok(());
            }
            "O144" | "S144x5" => {
                let Some(&definition) = el.attribute("R9").and_then(|id| self.definitions.get(id))
                else {
                    self.variant.unresolved += 1;
                    return Ok(());
                };
                for g in definition.children().filter(Node::is_element) {
                    self.walk(g, f, depth + 1, budget)?;
                }
                return Ok(());
            }
            "O17" => {
                let first = self.variant.primitives.len();
                self.connection(el, f, budget)?;
                first..self.variant.primitives.len()
            }
            "O26" | "O4" | "MacroVariant" => 0..0,
            "O37" => {
                for g in el
                    .children()
                    .filter(|n| n.tag_name().name().starts_with('O'))
                {
                    self.walk(g, frame, depth + 1, budget)?;
                }
                return Ok(());
            }
            name if name.starts_with('P') => return Ok(()),
            _ if el.attribute("A406") == Some("1") => return Ok(()),
            _ => return self.graphic(el, f, budget),
        };
        for g in el.children().filter(Node::is_element) {
            if pins.is_empty() || !is_pin_field(g) {
                self.walk(g, f, depth + 1, budget)?;
                continue;
            }
            // Drawing the designation as text would duplicate the pin label.
            charge_node(g, depth + 1, budget)?;
            if let Some(side) = label_side(g, f) {
                for pin in &mut self.variant.primitives[pins.clone()] {
                    if let Primitive::Connection { label_side, .. } = pin {
                        *label_side = Some(side);
                    }
                }
            }
        }
        Ok(())
    }

    fn graphic(&mut self, el: Node<'_, '_>, f: Frame, budget: &mut Budget) -> Result<()> {
        // Zero positions are often omitted, including line endpoints.
        let point = |k| xy(el.attribute(k).unwrap_or("0/0")).ok_or(Error::InvalidMacro);
        let prims = &mut self.variant.primitives;
        let mut line = |a, b| {
            prims.push(Primitive::Line {
                from: f.at(a),
                to: f.at(b),
            })
        };
        match el.tag_name().name() {
            "S31x5" | "O31" => line(point("A531")?, point("A532")?),
            "S89x5" | "O89" => {
                let a = point("A1651")?;
                let b = point("A1652")?;
                line(a, p(b.x, a.y));
                line(p(b.x, a.y), b);
                line(b, p(a.x, b.y));
                line(p(a.x, b.y), a);
            }
            "S34x5" | "O34" => {
                let mut pts = el
                    .attribute("A621")
                    .ok_or(Error::InvalidMacro)?
                    .trim_end_matches(';')
                    .split(';')
                    .map(|s| {
                        if s.is_empty() {
                            Ok(P::default())
                        } else {
                            xy(s).ok_or(Error::InvalidMacro)
                        }
                    });
                let first = pts.next().ok_or(Error::InvalidMacro)??;
                let mut prev = first;
                for next in pts {
                    budget.charge(96)?;
                    let next = next?;
                    line(prev, next);
                    prev = next;
                }
                if el.attribute("A623") != Some("0") {
                    line(prev, first);
                }
            }
            "S90x5" | "O90" => {
                let a = point("A1661")?;
                let b = point("A1662")?;
                prims.push(Primitive::Arc {
                    center: f.at((a + b) * 0.5),
                    axis_x: f.x * ((b.x - a.x) * 0.5),
                    axis_y: f.y * ((b.y - a.y) * 0.5),
                    start: 0.,
                    sweep: TAU,
                });
            }
            "S32x5" | "O32" => {
                let radius = point("A556")?;
                let ratio =
                    number(el.attribute("A557").unwrap_or("1")).ok_or(Error::InvalidMacro)?;
                let polar =
                    |key| number(el.attribute(key).unwrap_or("0")).ok_or(Error::InvalidMacro);
                let (from, to) = (polar("A553")?, polar("A554")?);
                // The file uses polar angles, the ellipse uses parametric angles.
                let parameter = |angle: f64| angle.sin().atan2(ratio * angle.cos());
                let start = parameter(from);
                let mut sweep = (parameter(to) - start).rem_euclid(TAU);
                if (to - from).rem_euclid(TAU) < 0.00001 {
                    sweep = TAU;
                }
                prims.push(Primitive::Arc {
                    center: f.at(point("A555")?),
                    axis_x: f.vector(radius),
                    axis_y: f.vector(p(-radius.y, radius.x) * ratio),
                    start,
                    sweep,
                });
            }
            "S30x5" | "O30" | "O83" | "S53x5" => {
                let label = is_pin_field(el);
                let stored = el
                    .attribute("A511")
                    .filter(|_| !label)
                    .or_else(|| stored_property(el));
                let id = el.attribute("A771");
                let raw = stored.or_else(|| {
                    let owner = el.parent_element()?;
                    let sub = el.attribute("A772").unwrap_or("0");
                    match (id?, sub) {
                        ("20038", "0") => owner.attribute("A185"),
                        ("20028", _) => owner
                            .attribute("A185")?
                            .split(';')
                            .nth(sub.parse::<usize>().ok()?.checked_sub(1)?),
                        ("20039", _) => owner.attribute("A186"),
                        _ => None,
                    }
                });
                let pos = match (raw, label) {
                    (None, _) => None,
                    (_, true) => el.attribute("A501").and_then(xy),
                    (_, false) => Some(point("A501")?),
                };
                let (Some(raw), Some(at)) = (raw, pos) else {
                    self.variant.unresolved += 1;
                    return Ok(());
                };
                budget.charge(raw.len())?;
                let mut text = display_text(raw);
                if stored.is_none() && id == Some("20038") {
                    text = text.replace(';', "\n");
                }
                if label && text.trim().is_empty() {
                    return Ok(());
                }
                let style = child(el, "S54x505");
                let field = |key| style.and_then(|s| s.attribute(key));
                let size = field("A961")
                    .and_then(number)
                    .filter(|v| *v > 0.)
                    .unwrap_or(if label { 2. } else { 2.5 });
                let angle = field("A962").and_then(number).unwrap_or_default();
                let axis = f.x * angle.cos() + f.y * angle.sin();
                let alignment = field("A966")
                    .and_then(|s| s.parse().ok())
                    .unwrap_or_default();
                prims.push(Primitive::Text {
                    at: f.at(at),
                    text,
                    size,
                    angle: axis.y.atan2(axis.x),
                    alignment,
                });
            }
            _ => self.variant.unresolved += 1,
        }
        Ok(())
    }
}

pub fn decode(path: &str, bytes: &[u8], budget: &mut Budget) -> Result<Macro> {
    let source = xml::text(bytes)?;
    let doc = xml::parse(&source)?;
    let root = doc.root_element();
    if !root.tag_name().name().ends_with("PxfRoot") || root.attribute("Type") != Some("WindowMacro")
    {
        return Err(Error::InvalidMacro);
    }
    let name = root.attribute("Name").unwrap_or_default().to_owned();
    budget.charge(name.len())?;
    let mut variants = Vec::new();
    let mut seen = BTreeSet::new();
    for v in root
        .children()
        .filter(|n| n.tag_name().name() == "MacroVariant")
    {
        let n = |k| {
            v.attribute(k)
                .and_then(|s| s.parse::<u32>().ok())
                .ok_or(Error::InvalidMacro)
        };
        let (function_type, id) = (n("MacroFuncType")?, n("VariantId")?);
        if !seen.insert((function_type, id)) {
            return Err(Error::InvalidMacro);
        }
        let origin = v
            .attribute("ReferencePoint")
            .and_then(xy)
            .ok_or(Error::InvalidMacro)?;
        let mut drawing = Drawing {
            definitions: v
                .descendants()
                .filter(|e| e.tag_name().name() == "O5")
                .filter_map(|e| Some((e.attribute("A1")?, e)))
                .collect(),
            libraries: v
                .children()
                .filter(|e| e.tag_name().name() == "ESymLib")
                .filter_map(|e| Some((e.attribute("ID")?, e.attribute("Name")?)))
                .collect(),
            variant: Variant {
                function_type,
                id,
                description: language_text(v.attribute("Description").unwrap_or("")),
                ..Default::default()
            },
        };
        let frame = Frame {
            origin: p(-origin.x, origin.y),
            x: p(1., 0.),
            y: p(0., -1.),
        };
        if matches!(function_type, 1 | 2 | 4 | 6) {
            drawing.walk(v, frame, 0, budget)?;
        } else {
            budget.charge(96 + drawing.variant.description.len())?;
            drawing.variant.unresolved = 1;
        }
        variants.push(drawing.variant);
    }
    if variants.is_empty() {
        return Err(Error::InvalidMacro);
    }
    Ok(Macro {
        path: path.into(),
        name,
        variants,
    })
}
