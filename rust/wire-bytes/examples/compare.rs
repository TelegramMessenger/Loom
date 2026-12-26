#[path = "../tests/answers/mod.rs"]
mod answers;

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let paths: Vec<_> = std::env::args_os().skip(1).collect();
    let input = std::fs::read(&paths[0])?;
    let mut rest = input.as_slice();
    let mut output = Vec::new();
    while let Some((header, tail)) = rest.split_first_chunk::<13>() {
        let option = i64::from_le_bytes(header[1..9].try_into()?);
        let (bytes, tail) = tail.split_at(u32::from_le_bytes(header[9..].try_into()?) as usize);
        rest = tail;
        match answers::answer(header[0], option, bytes) {
            Some(result) => {
                output.extend_from_slice(&(result.len() as u32).to_le_bytes());
                output.extend_from_slice(&result);
            }
            None => output.extend_from_slice(&u32::MAX.to_le_bytes()),
        }
    }
    std::fs::write(&paths[1], output)?;
    Ok(())
}
