// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.

use crate::{Error, Result};
use flate2::bufread::DeflateDecoder;
use rawzip::{CompressionMethod, ZipLocator, ZipSliceArchive};
use sevenz_rust2::{ArchiveReader, EntryDecision, Password};
use std::collections::BTreeMap;
use std::io::{Cursor, Read};

const MAX_ENTRIES: usize = 4096;
const MAX_UNPACKED: u64 = 128 << 20;
const MAX_ENTRY: u64 = 32 << 20;
const DECODER_KIB: usize = 64 << 10;

pub type Files = BTreeMap<String, Vec<u8>>;

pub fn path(name: &str) -> Result<String> {
    let name = name.replace('\\', "/");
    if name.len() > 1024 || name.split('/').count() > 16 {
        return Err(Error::LimitExceeded);
    }
    if name.contains(':')
        || name.chars().any(char::is_control)
        || name
            .split('/')
            .any(|p| p.trim_end_matches([' ', '.']).is_empty())
    {
        return Err(Error::UnsafePath);
    }
    Ok(name)
}

struct Archive {
    files: Files,
    left: u64,
    count: usize,
}

// rawzip can correct offsets or fall back to a classic footer. Neither proves
// that the declared directory ends exactly at the record that describes it.
fn matches_directory(zip: &ZipSliceArchive<&[u8]>) -> bool {
    let (prefix, end) = zip.get_ref().split_at(zip.eocd_offset() as usize);
    let offset = zip.directory_offset();
    let count = zip.entries_hint();
    if (count != 0) != prefix.starts_with(b"PK\x03\x04") {
        return false;
    }
    let agrees = |size: u64, extended: bool| {
        let field = |bytes: &[u8], value: u64| {
            let mut padded = [0; 8];
            padded[..bytes.len()].copy_from_slice(bytes);
            u64::from_le_bytes(padded) == value || extended && bytes.iter().all(|&b| b == 0xff)
        };
        (count != 0 || (offset == 0 && size == 0))
            && field(&end[4..6], 0)
            && field(&end[6..8], 0)
            && field(&end[8..10], count)
            && field(&end[10..12], count)
            && field(&end[12..16], size)
            && field(&end[16..20], offset)
    };
    if zip
        .eocd_offset()
        .checked_sub(offset)
        .is_some_and(|size| agrees(size, false))
    {
        return true;
    }
    let Some((before, locator)) = prefix.split_last_chunk::<20>() else {
        return false;
    };
    if !locator.starts_with(b"PK\x06\x07")
        || locator[4..8] != [0; 4]
        || locator[16..] != 1_u32.to_le_bytes()
    {
        return false;
    }
    let start = u64::from_le_bytes(locator[8..16].try_into().unwrap());
    let Some(size) = start.checked_sub(offset) else {
        return false;
    };
    if start > before.len() as u64 {
        return false;
    }
    let record = &before[start as usize..];
    record.starts_with(b"PK\x06\x06")
        && record.len() >= 56
        && record[4..12] == ((record.len() - 12) as u64).to_le_bytes()
        && record[16..24] == [0; 8]
        && record[24..32] == count.to_le_bytes()
        && record[32..40] == count.to_le_bytes()
        && record[40..48] == size.to_le_bytes()
        && record[48..56] == offset.to_le_bytes()
        && agrees(size, true)
}

impl Archive {
    fn add(&mut self, name: &str, directory: bool, size: u64, data: impl Read) -> Result<()> {
        self.count += 1;
        if self.count > MAX_ENTRIES || size > self.left.min(MAX_ENTRY) {
            return Err(Error::LimitExceeded);
        }
        let name = if directory {
            name.strip_suffix(['/', '\\']).unwrap_or(name)
        } else {
            name
        };
        let key = path(name)?.to_ascii_lowercase();
        if directory {
            return if size == 0 {
                Ok(())
            } else {
                Err(Error::InvalidArchive)
            };
        }
        let mut buf = Vec::new();
        data.take(size + 1)
            .read_to_end(&mut buf)
            .map_err(|_| Error::InvalidArchive)?;
        if buf.len() as u64 != size || self.files.insert(key, buf).is_some() {
            return Err(Error::InvalidArchive);
        }
        self.left -= size;
        Ok(())
    }

    fn zip(&mut self, bytes: &[u8]) -> Result<()> {
        let len = bytes.len() as u64;
        let start = len.saturating_sub(22 + u64::from(u16::MAX));
        let mut end = len;
        let mut selected = None;
        while end > start {
            let locator = ZipLocator::new().max_search_space(end - start);
            let zip = match locator.locate_in_slice_with_end(bytes, end) {
                Ok(zip) => zip,
                Err((_, error)) => {
                    let Some(offset) = error.eocd_offset() else {
                        break;
                    };
                    end = offset;
                    continue;
                }
            };
            end = zip.eocd_offset();
            if zip.end_offset() != len || !matches_directory(&zip) {
                continue;
            }
            // rawzip treats a ZIP64 end record at offset zero as absent.
            if zip.entries_hint() != 0 {
                let Ok(count) = zip
                    .entries()
                    .take(MAX_ENTRIES + 1)
                    .try_fold(0, |n, entry| entry.map(|_| n + 1))
                else {
                    continue;
                };
                if count > MAX_ENTRIES {
                    return Err(Error::LimitExceeded);
                }
                if count as u64 != zip.entries_hint() {
                    continue;
                }
            }
            if selected.replace(zip).is_some() {
                return Err(Error::InvalidArchive);
            }
        }
        let zip = selected.ok_or(Error::InvalidArchive)?;
        if zip.entries_hint() == 0 {
            return Ok(());
        }
        self.zip_entries(zip)
    }

    fn zip_entries(&mut self, zip: ZipSliceArchive<&[u8]>) -> Result<()> {
        let mut entries = zip.entries();
        while let Some(entry) = entries.next_entry().map_err(|_| Error::InvalidArchive)? {
            let local = zip
                .get_entry(entry.wayfinder())
                .map_err(|_| Error::InvalidArchive)?;
            let header = local.local_header();
            if entry.mode().is_symlink()
                || entry.file_path().as_bytes() != header.file_path().as_bytes()
            {
                return Err(Error::UnsafePath);
            }
            if entry.flags().is_encrypted() || header.flags().is_encrypted() {
                return Err(Error::InvalidArchive);
            }
            let name =
                std::str::from_utf8(entry.file_path().as_bytes()).map_err(|_| Error::UnsafePath)?;
            let size = entry.uncompressed_size_hint();
            let data = local.data();
            match entry.compression_method() {
                CompressionMethod::STORE => {
                    self.add(name, entry.is_dir(), size, local.verifying_reader(data))?
                }
                CompressionMethod::DEFLATE => self.add(
                    name,
                    entry.is_dir(),
                    size,
                    local.verifying_reader(DeflateDecoder::new(data)),
                )?,
                _ => return Err(Error::InvalidArchive),
            }
        }
        Ok(())
    }

    fn seven_zip(&mut self, bytes: &[u8]) -> Result<()> {
        let map_error = |error| match error {
            sevenz_rust2::Error::MaxMemLimited { .. } => Error::LimitExceeded,
            _ => Error::InvalidArchive,
        };
        let mut reader = ArchiveReader::new_with_memory_limit(
            Cursor::new(bytes),
            Password::empty(),
            DECODER_KIB,
        )
        .map_err(map_error)?;
        reader.set_thread_count(1);
        let entries = &reader.archive().files;
        if entries.len() > MAX_ENTRIES {
            return Err(Error::LimitExceeded);
        }
        reader
            .archive()
            .blocks
            .iter()
            .try_fold(self.left, |remaining, block| {
                remaining
                    .checked_sub(block.get_unpack_size())
                    .ok_or(Error::LimitExceeded)
            })?;
        let mut left = self.left;
        for entry in entries {
            if entry.size() > left.min(MAX_ENTRY) {
                return Err(Error::LimitExceeded);
            }
            left -= entry.size();
            let attributes = entry.windows_attributes();
            if entry.is_anti_item()
                || attributes & 0x400 != 0
                || (attributes >> 16) & 0xf000 == 0xa000
            {
                return Err(Error::UnsafePath);
            }
        }
        let mut result = Ok(());
        reader
            .for_each_entries_with_decision(|entry, data| {
                result = self.add(entry.name(), entry.is_directory(), entry.size(), data);
                Ok(if result.is_ok() {
                    EntryDecision::Continue
                } else {
                    EntryDecision::Stop
                })
            })
            .map_err(map_error)?;
        result
    }
}

pub fn unpack(bytes: &[u8]) -> Result<Files> {
    let mut archive = Archive {
        files: Files::new(),
        left: MAX_UNPACKED,
        count: 0,
    };
    // An empty ZIP starts with the end of the central directory.
    if bytes.starts_with(b"PK\x03\x04")
        || bytes.starts_with(b"PK\x05\x06")
        || bytes.starts_with(b"PK\x06\x06")
    {
        archive.zip(bytes)?;
    } else {
        archive.seven_zip(bytes)?;
    }
    Ok(archive.files)
}
