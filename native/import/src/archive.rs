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

// rawzip treats a ZIP64 end record at offset zero as absent and can fall back to a conflicting footer.
fn empty_zip64(before_end: &[u8], classic: &[u8]) -> bool {
    let Some((record, locator)) = before_end.split_last_chunk::<20>() else {
        return false;
    };
    let zero_or_sentinel =
        |field: &[u8]| field.iter().all(|&b| b == 0) || field.iter().all(|&b| b == 0xff);
    record.starts_with(b"PK\x06\x06")
        && record.len() >= 56
        && record[4..12] == ((record.len() - 12) as u64).to_le_bytes()
        && record[16..56] == [0; 40]
        && locator.starts_with(b"PK\x06\x07")
        && locator[4..16] == [0; 12]
        && locator[16..] == 1_u32.to_le_bytes()
        && classic[4..12].chunks(2).all(zero_or_sentinel)
        && classic[12..20].chunks(4).all(zero_or_sentinel)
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
        const END_SIZE: usize = 22;
        // A comment can contain another signature, even a complete empty end record.
        let start = bytes.len().saturating_sub(END_SIZE + u16::MAX as usize);
        for (i, end) in bytes[start..].windows(END_SIZE).enumerate().rev() {
            let offset = start + i;
            if !end.starts_with(b"PK\x05\x06")
                || offset + END_SIZE + u16::from_le_bytes([end[20], end[21]]) as usize
                    != bytes.len()
            {
                continue;
            }
            let Ok(zip) = ZipLocator::new().locate_in_slice_with_end(bytes, (offset + 4) as u64)
            else {
                continue;
            };
            let prefix = &bytes[..offset];
            if bytes.starts_with(b"PK\x03\x04") {
                let size = u32::from_le_bytes([end[12], end[13], end[14], end[15]]);
                let has_locator = prefix
                    .last_chunk::<20>()
                    .is_some_and(|s| s.starts_with(b"PK\x06\x07"));
                if (has_locator || zip.directory_offset() + u64::from(size) == offset as u64)
                    && prefix
                        .get(zip.directory_offset() as usize..)
                        .is_some_and(|s| s.starts_with(b"PK\x01\x02"))
                {
                    return self.zip_entries(zip);
                }
            } else if zip.entries_hint() == 0
                && zip.directory_offset() == 0
                && ((offset == 0 && end[4..20] == [0; 16]) || empty_zip64(prefix, end))
            {
                return Ok(());
            }
        }
        Err(Error::InvalidArchive)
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
