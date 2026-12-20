// SPDX-License-Identifier: GPL-3.0-or-later
#![forbid(unsafe_code)]

use serde::Serialize;
use std::{
    env,
    fs::File,
    io::{self, Read, Write},
    process::ExitCode,
    sync::mpsc::{self, RecvTimeoutError},
    thread,
    time::Duration,
};

mod archive;
mod edz;
mod ema;
mod parts_xml;
mod xml;

const VERSION: u8 = 1;
const INPUT_LIMIT: u64 = 64 << 20;
const OUTPUT_LIMIT: usize = 32 << 20;
const TIME_LIMIT: Duration = Duration::from_secs(30);

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
enum Error {
    Usage,
    InputIo,
    InvalidArchive,
    UnsafePath,
    MissingManifest,
    InvalidManifest,
    InvalidXml,
    NoParts,
    InvalidMacro,
    LimitExceeded,
    Timeout,
    Internal,
}

impl Error {
    fn exit(self) -> u8 {
        match self {
            Self::Usage => 2,
            Self::InputIo => 3,
            Self::InvalidArchive | Self::UnsafePath => 4,
            Self::MissingManifest
            | Self::InvalidManifest
            | Self::InvalidXml
            | Self::NoParts
            | Self::InvalidMacro => 5,
            Self::LimitExceeded => 6,
            Self::Timeout => 7,
            Self::Internal => 8,
        }
    }
}

type Result<T> = std::result::Result<T, Error>;

// Repeated references can expand a small definition many times before serialization.
struct Budget(usize);

impl Budget {
    fn charge(&mut self, bytes: usize) -> Result<()> {
        self.0 = self.0.checked_sub(bytes).ok_or(Error::LimitExceeded)?;
        Ok(())
    }
}

#[derive(Default)]
struct Output(Vec<u8>);

impl Write for Output {
    fn write(&mut self, chunk: &[u8]) -> io::Result<usize> {
        if chunk.len() > OUTPUT_LIMIT - self.0.len() {
            return Err(io::Error::other("size limit"));
        }
        self.0.extend_from_slice(chunk);
        Ok(chunk.len())
    }

    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}

fn convert() -> Result<Vec<u8>> {
    let args: Vec<_> = env::args_os().skip(1).collect();
    if args.len() != 2 || args[0] != "edz" {
        return Err(Error::Usage);
    }
    let file = File::open(&args[1]).map_err(|_| Error::InputIo)?;
    let metadata = file.metadata().map_err(|_| Error::InputIo)?;
    if !metadata.is_file() {
        return Err(Error::InputIo);
    }
    if metadata.len() > INPUT_LIMIT {
        return Err(Error::LimitExceeded);
    }
    let mut bytes = Vec::new();
    file.take(INPUT_LIMIT + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| Error::InputIo)?;
    if bytes.len() as u64 > INPUT_LIMIT {
        return Err(Error::LimitExceeded);
    }
    let files = archive::unpack(&bytes)?;
    drop(bytes);
    let package = edz::read(&files)?;
    let mut output = Output::default();
    serde_json::to_writer(&mut output, &package).map_err(|_| Error::LimitExceeded)?;
    Ok(output.0)
}

fn main() -> ExitCode {
    let (sender, receiver) = mpsc::channel();
    thread::spawn(move || {
        let _ = sender.send(convert());
    });
    let result = receiver.recv_timeout(TIME_LIMIT).unwrap_or_else(|error| {
        Err(match error {
            RecvTimeoutError::Timeout => Error::Timeout,
            RecvTimeoutError::Disconnected => Error::Internal,
        })
    });
    let (output, status) = match result {
        Ok(data) => (data, 0),
        Err(code) => (
            serde_json::json!({"version": VERSION, "code": code})
                .to_string()
                .into_bytes(),
            code.exit(),
        ),
    };
    if io::stdout().lock().write_all(&output).is_err() {
        return ExitCode::from(Error::InputIo.exit());
    }
    ExitCode::from(status)
}
