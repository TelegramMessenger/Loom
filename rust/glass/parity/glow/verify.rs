#![forbid(unsafe_code)]

use std::io::{self, Read};

#[path = "../../src/glow.rs"]
mod glow;

fn word(input: &mut impl Read) -> io::Result<u64> {
    let mut bytes = [0; 8];
    input.read_exact(&mut bytes)?;
    Ok(u64::from_le_bytes(bytes))
}

fn bytes(input: &mut impl Read, len: u64) -> io::Result<Vec<u8>> {
    let size = usize::try_from(len).map_err(io::Error::other)?;
    if size > 1_048_576 {
        return Err(io::Error::other("Слишком большой блок во входном потоке"));
    }
    let mut bytes = vec![0; size];
    input.read_exact(&mut bytes)?;
    Ok(bytes)
}

fn buffer(input: &mut impl Read) -> io::Result<Vec<u8>> {
    let len = word(input)?;
    bytes(input, len)
}

fn same<T: PartialEq + std::fmt::Debug>(actual: T, expected: T, name: &str) -> io::Result<()> {
    if actual == expected {
        Ok(())
    } else {
        Err(io::Error::other(format!(
            "{name} расходится между Swift и Rust"
        )))
    }
}

fn main() -> io::Result<()> {
    let mut input = io::stdin().lock();
    same(
        word(&mut input)?,
        glow::NOISE_SIDE as u64,
        "Сторона таблицы шума",
    )?;
    same(
        buffer(&mut input)?.as_slice(),
        &glow::NOISE[..],
        "Таблица шума",
    )?;
    same(
        word(&mut input)?,
        glow::SHADOWS.len() as u64,
        "Число описателей теней",
    )?;
    for shadow in glow::SHADOWS {
        for field in [shadow.offset, shadow.side, shadow.left, shadow.top] {
            same(word(&mut input)?, field as u64, "Метаданные тени")?;
        }
        same(
            word(&mut input)?,
            shadow.base_side.to_bits(),
            "Биты baseSide",
        )?;
    }
    same(
        buffer(&mut input)?.as_slice(),
        &glow::SHADOW_TEXELS[..],
        "Таблица теней",
    )?;

    let cases = word(&mut input)?;
    let mut output = [0_u8; 257];
    for index in 0..cases {
        let count = word(&mut input)?;
        let parts = (0..count)
            .map(|_| String::from_utf8(buffer(&mut input)?).map_err(io::Error::other))
            .collect::<Result<Vec<_>, _>>()?;
        let parts = parts.iter().map(String::as_str).collect::<Vec<_>>();
        let len = word(&mut input)?;
        let expected = if len == u64::MAX {
            None
        } else {
            Some(bytes(&mut input, len)?)
        };
        let actual = glow::decode_base64_into(&parts, &mut output).map(|size| &output[..size]);
        if actual != expected.as_deref() {
            return Err(io::Error::other(format!(
                "Случай {index}, {parts:?}. Swift {expected:?}, Rust {actual:?}"
            )));
        }
    }

    if input.read(&mut [0])? != 0 {
        return Err(io::Error::other("После последнего случая остались данные"));
    }
    println!("Побайтно совпали 22 804 байта таблиц, 6 описателей теней и {cases} случаев Base64");
    Ok(())
}
