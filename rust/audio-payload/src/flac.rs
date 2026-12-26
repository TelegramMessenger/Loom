use crate::{Error, Limits, Payload};

use crate::bits::Bits;

pub(crate) fn audio_bytes(mut input: &[u8]) -> &[u8] {
    if let Some(head) = input.first_chunk::<10>() {
        if &head[..3] == b"ID3" {
            let n = head[6..10]
                .iter()
                .fold(0usize, |size, b| size << 7 | usize::from(b & 127));
            input = input
                .get(n + if head[5] & 16 == 0 { 10 } else { 20 }..)
                .unwrap_or_default();
        }
    }
    input
}

fn metadata(input: &[u8]) -> Result<(&[u8; 34], &[u8]), Error> {
    let mut input = audio_bytes(input)
        .strip_prefix(b"fLaC")
        .ok_or(Error::BadMagic)?;
    let mut stream = None;
    loop {
        let (head, rest) = input.split_first_chunk::<4>().ok_or(Error::Truncated)?;
        let kind = head[0] & 127;
        if kind == 127 || (kind == 0) != stream.is_none() {
            return Err(Error::BadFormat);
        }
        let size = u32::from_be_bytes([0, head[1], head[2], head[3]]) as usize;
        let (body, rest) = rest.split_at_checked(size).ok_or(Error::Truncated)?;
        if kind == 0 {
            stream = Some(body);
        }
        if head[0] & 128 != 0 {
            return Ok((
                stream
                    .ok_or(Error::BadFormat)?
                    .try_into()
                    .map_err(|_| Error::BadFormat)?,
                rest,
            ));
        }
        input = rest;
    }
}

const RATES: [u32; 11] = [
    88200, 176400, 192000, 8000, 16000, 22050, 24000, 32000, 44100, 48000, 96000,
];
const DEPTHS: [u32; 8] = [0, 8, 12, 0, 16, 20, 24, 32];

fn header_crc(bytes: &[u8]) -> u8 {
    let mut value = 0u8;
    for byte in bytes {
        value ^= byte;
        for _ in 0..8 {
            value = (value << 1) ^ if value & 128 != 0 { 7 } else { 0 };
        }
    }
    value
}

const FRAME_CRC: [[u16; 256]; 8] = {
    let mut table = [[0; 256]; 8];
    let mut i = 0;
    while i < 256 {
        let mut value = (i as u16) << 8;
        let mut bit = 0;
        while bit < 8 {
            value = (value << 1) ^ if value & 0x8000 != 0 { 0x8005 } else { 0 };
            bit += 1;
        }
        table[0][i] = value;
        i += 1;
    }
    let mut stage = 1;
    while stage < 8 {
        let mut i = 0;
        while i < 256 {
            let old = table[stage - 1][i];
            table[stage][i] = (old << 8) ^ table[0][(old >> 8) as usize];
            i += 1;
        }
        stage += 1;
    }
    table
};

struct Header {
    number: u64,
    by_sample: bool,
    count: usize,
    layout: usize,
}

impl Header {
    fn parse(
        bits: &mut Bits<'_>,
        rate: u32,
        channels: usize,
        depth: u32,
        max_block: usize,
    ) -> Result<Self, Error> {
        bits.require(48)?;
        if bits.read(15) != 0x7ffc {
            return Err(Error::BadFormat);
        }
        let by_sample = bits.read(1) != 0;
        let size = bits.read(4);
        let speed = bits.read(4) as usize;
        let layout = bits.read(4) as usize;
        let width = bits.read(3) as usize;
        if bits.read(1) != 0 {
            return Err(Error::BadFormat);
        }
        let first = bits.read(8) as u8;
        if first & 0xc0 == 0x80 || first == 255 {
            return Err(Error::BadFormat);
        }
        let more = first.leading_ones().saturating_sub(1);
        let mut number = u64::from(if more == 0 {
            first
        } else {
            first & (63 >> more)
        });
        for _ in 0..more {
            if bits.read(2) != 2 {
                return Err(Error::BadFormat);
            }
            number = number << 6 | bits.read(6);
        }
        let count = match size {
            0 => return Err(Error::BadFormat),
            1 => 192,
            2..=5 => 144 << size,
            6 => bits.read(8) as usize + 1,
            7 => bits.read(16) as usize + 1,
            _ => 1 << size,
        };
        let found = match speed {
            0 => rate,
            12 => bits.read(8) as u32 * 1000,
            13 => bits.read(16) as u32,
            14 => bits.read(16) as u32 * 10,
            15 => return Err(Error::BadFormat),
            _ => RATES[speed - 1],
        };
        bits.require(8)?;
        let crc = header_crc(&bits.bytes[..bits.position / 8]);
        if u64::from(crc) != bits.read(8)
            || found != rate
            || (width != 0 && DEPTHS[width] != depth)
            || (if layout < 8 { layout + 1 } else { 2 }) != channels
            || layout > 10
            || count > max_block
        {
            return Err(Error::BadFormat);
        }
        Ok(Self {
            number,
            by_sample,
            count,
            layout,
        })
    }

    fn follows(&self, previous: &Self) -> bool {
        self.number
            .checked_sub(previous.number)
            .is_some_and(|step| step == previous.count as u64 || (step == 1 && !previous.by_sample))
    }
}

fn residuals(bits: &mut Bits<'_>, output: &mut [i32], order: usize) -> Result<(), Error> {
    let method = bits.read(2) as u32;
    let parts = 1usize << bits.read(4);
    let length = output.len() / parts;
    if method > 1 || output.len() % parts != 0 || length < order {
        return Err(Error::BadFormat);
    }
    let width = 4 + method;
    let escape = (1 << width) - 1;
    let mut start = order;
    for part in 1..=parts {
        let end = part * length;
        let parameter = bits.read(width) as u32;
        if parameter == escape {
            let width = bits.read(5) as u32;
            bits.require((end - start) * width as usize)?;
            for sample in &mut output[start..end] {
                *sample = bits.signed(width);
            }
        } else {
            let mut overflow = false;
            for sample in &mut output[start..end] {
                let word = bits.window();
                let leading = word.leading_zeros();
                let consumed = leading + 1 + parameter;
                let (zeros, folded) = if consumed <= 56 && bits.require(consumed as usize).is_ok() {
                    bits.skip(consumed as usize);
                    let remainder = (word >> (64 - consumed)) & ((1 << parameter) - 1);
                    (
                        u64::from(leading),
                        (u64::from(leading) << parameter) | remainder,
                    )
                } else {
                    let zeros = bits.zeros()? as u64;
                    (zeros, (zeros << parameter) | bits.read(parameter))
                };
                overflow |= zeros > u64::from(u32::MAX >> parameter);
                *sample = (folded >> 1) as i32 ^ -(folded as i32 & 1);
            }
            if overflow {
                return Err(Error::BadFormat);
            }
            bits.require(0)?;
        }
        start = end;
    }
    Ok(())
}

fn restore_fixed(output: &mut [i32], order: usize) {
    match order {
        1 => {
            let mut level = output[0];
            for sample in &mut output[1..] {
                level = level.wrapping_add(*sample);
                *sample = level;
            }
        }
        2 => {
            let mut level = output[1];
            let mut first = output[1].wrapping_sub(output[0]);
            for sample in &mut output[2..] {
                first = first.wrapping_add(*sample);
                level = level.wrapping_add(first);
                *sample = level;
            }
        }
        3 => {
            let mut level = output[2];
            let mut first = output[2].wrapping_sub(output[1]);
            let mut second = output[2]
                .wrapping_sub(output[1])
                .wrapping_sub(output[1].wrapping_sub(output[0]));
            for sample in &mut output[3..] {
                second = second.wrapping_add(*sample);
                first = first.wrapping_add(second);
                level = level.wrapping_add(first);
                *sample = level;
            }
        }
        4 => {
            let mut level = output[3];
            let mut first = output[3].wrapping_sub(output[2]);
            let mut second = output[3]
                .wrapping_sub(output[2])
                .wrapping_sub(output[2].wrapping_sub(output[1]));
            let mut third = output[3]
                .wrapping_sub(output[2])
                .wrapping_sub(output[2].wrapping_sub(output[1]))
                .wrapping_sub(
                    output[2]
                        .wrapping_sub(output[1])
                        .wrapping_sub(output[1].wrapping_sub(output[0])),
                );
            for sample in &mut output[4..] {
                third = third.wrapping_add(*sample);
                second = second.wrapping_add(third);
                first = first.wrapping_add(second);
                level = level.wrapping_add(first);
                *sample = level;
            }
        }
        _ => {}
    }
}

fn channel(bits: &mut Bits<'_>, output: &mut [i32], full_depth: u32) -> Result<(), Error> {
    if bits.read(1) != 0 {
        return Err(Error::BadFormat);
    }
    let kind = bits.read(6) as usize;
    let wasted = if bits.read(1) == 1 {
        bits.zeros()? + 1
    } else {
        0
    };
    if wasted >= full_depth as usize {
        return Err(Error::BadFormat);
    }
    let depth = full_depth - wasted as u32;
    match kind {
        0 => output.fill(bits.signed(depth)),
        1 => {
            bits.require(output.len() * depth as usize)?;
            if bits.position % 8 == 0 && matches!(depth, 8 | 16 | 24) {
                let start = bits.position / 8;
                let byte_count = output.len() * depth as usize / 8;
                let bytes = &bits.bytes[start..start + byte_count];
                match depth {
                    8 => {
                        for (sample, &word) in output.iter_mut().zip(bytes) {
                            *sample = i32::from(word as i8);
                        }
                    }
                    16 => {
                        for (sample, &word) in output.iter_mut().zip(bytes.as_chunks::<2>().0) {
                            *sample = i32::from(i16::from_be_bytes(word));
                        }
                    }
                    _ => {
                        for (sample, &[a, b, c]) in output.iter_mut().zip(bytes.as_chunks::<3>().0)
                        {
                            *sample = i32::from_be_bytes([a, b, c, 0]) >> 8;
                        }
                    }
                }
                bits.skip(byte_count * 8);
            } else {
                for sample in output.iter_mut() {
                    *sample = bits.signed(depth);
                }
            }
        }
        8..=12 | 32..=63 => {
            let order = if kind < 32 { kind - 8 } else { kind - 31 };
            if order > output.len() {
                return Err(Error::BadFormat);
            }
            for sample in &mut output[..order] {
                *sample = bits.signed(depth);
            }
            let mut taps = [0i32; 32];
            if kind < 32 {
                residuals(bits, output, order)?;
                restore_fixed(output, order);
            } else {
                let precision = bits.read(4) as u32 + 1;
                let shift = bits.signed(5);
                if precision == 16 || shift < 0 {
                    return Err(Error::BadFormat);
                }
                for tap in taps[..order].iter_mut().rev() {
                    *tap = bits.signed(precision);
                }
                let narrow = depth + precision + order.ilog2() <= 32;
                let shift = shift as u32;
                residuals(bits, output, order)?;
                for index in order..output.len() {
                    let window = &output[index - order..index];
                    let sum = window.iter().zip(&taps[..order]).fold(0i64, |a, (&x, &w)| {
                        a.wrapping_add(i64::from(x) * i64::from(w))
                    });
                    let predicted = if narrow {
                        (sum as i32) >> shift
                    } else {
                        (sum >> shift) as i32
                    };
                    output[index] = output[index].wrapping_add(predicted);
                }
            }
        }
        _ => return Err(Error::BadFormat),
    }
    bits.require(0)?;
    if wasted > 0 {
        for sample in output {
            *sample <<= wasted;
        }
    }
    Ok(())
}

fn is_tail(bytes: &[u8]) -> bool {
    bytes.starts_with(b"APETAGEX")
        || bytes.len() == 128 && bytes.starts_with(b"TAG")
        || bytes.iter().all(|b| *b == 0)
}

pub fn decode_flac(input: &[u8], limits: Limits) -> Result<Payload, Error> {
    if !i64::try_from(input.len()).is_ok_and(|n| n <= limits.max_file_bytes) {
        return Err(Error::LimitExceeded);
    }
    let (info, mut audio) = metadata(input)?;
    let block = u16::from_be_bytes([info[2], info[3]]) as usize;
    let format = u64::from_be_bytes(info[10..18].try_into().map_err(|_| Error::BadFormat)?);
    let rate = (format >> 44) as u32;
    let channels = ((format >> 41) & 7) as usize + 1;
    let depth = ((format >> 36) & 31) as u32 + 1;
    let total = (format & 0xf_ffff_ffff) as usize;
    if block < 16
        || !(4..=24).contains(&depth)
        || channels as i64 > limits.max_channels
        || i64::from(rate) < limits.min_sample_rate
        || i64::from(rate) > limits.max_sample_rate
    {
        return Err(Error::BadFormat);
    }
    let max_frames = limits.max_frames(i64::from(rate));
    let budget = limits.max_payload_bytes.saturating_sub(16).max(0) / 4 / channels as i64;
    let longest = max_frames.min(budget) as usize;
    if total > longest {
        return Err(Error::LimitExceeded);
    }
    let capacity = total
        .min(input.len().saturating_mul(8) / channels)
        .min(1 << 20);
    let mut planes = crate::track::planes(channels, capacity)?;
    let mut scratch = vec![vec![0i32; block]; channels];
    let mut last: Option<Header> = None;
    while if total > 0 {
        planes[0].len() < total
    } else {
        !is_tail(audio)
    } {
        let mut bits = Bits::new(audio)?;
        let head = Header::parse(&mut bits, rate, channels, depth, block)?;
        if last.as_ref().is_some_and(|prev| !head.follows(prev)) {
            return Err(Error::BadFormat);
        }
        if head.count > longest - planes[0].len() {
            return Err(Error::LimitExceeded);
        }
        for (index, buf) in scratch.iter_mut().enumerate() {
            let side = if head.layout == 9 {
                index == 0
            } else {
                head.layout >= 8 && index == 1
            };
            channel(&mut bits, &mut buf[..head.count], depth + u32::from(side))?;
        }
        let end = bits.position.div_ceil(8);
        let (frame, rest) = audio.split_at_checked(end).ok_or(Error::Truncated)?;
        let (expected, rest) = rest.split_first_chunk::<2>().ok_or(Error::Truncated)?;
        let (blocks, tail) = frame.as_chunks::<8>();
        let mut checksum = 0u16;
        for &[a, b, c, d, e, f, g, h] in blocks {
            let [high, low] = checksum.to_be_bytes();
            checksum = FRAME_CRC[7][usize::from(a ^ high)]
                ^ FRAME_CRC[6][usize::from(b ^ low)]
                ^ FRAME_CRC[5][usize::from(c)]
                ^ FRAME_CRC[4][usize::from(d)]
                ^ FRAME_CRC[3][usize::from(e)]
                ^ FRAME_CRC[2][usize::from(f)]
                ^ FRAME_CRC[1][usize::from(g)]
                ^ FRAME_CRC[0][usize::from(h)];
        }
        for byte in tail {
            checksum = (checksum << 8) ^ FRAME_CRC[0][((checksum >> 8) as u8 ^ byte) as usize];
        }
        if checksum != u16::from_be_bytes(*expected) {
            return Err(Error::BadFormat);
        }
        if head.layout >= 8 {
            let (first, second) = scratch.split_at_mut(1);
            for (a, b) in first[0][..head.count].iter_mut().zip(&mut second[0]) {
                match head.layout {
                    8 => *b = a.wrapping_sub(*b),
                    9 => *a = a.wrapping_add(*b),
                    _ => {
                        let sum = (*a << 1) | (*b & 1);
                        (*a, *b) = (sum.wrapping_add(*b) >> 1, sum.wrapping_sub(*b) >> 1);
                    }
                }
            }
        }
        for (plane, decoded) in planes.iter_mut().zip(&scratch) {
            plane
                .try_reserve(head.count)
                .map_err(|_| Error::LimitExceeded)?;
            plane.extend(
                decoded[..head.count]
                    .iter()
                    .map(|&sample| (sample << (32 - depth)) as f32 / 2_147_483_648.0),
            );
        }
        audio = rest;
        last = Some(head);
    }
    let frames = planes[0].len();
    if frames == 0 || total != 0 && frames != total {
        return Err(Error::BadFormat);
    }
    let mut planes = planes.into_iter();
    let mut samples = planes.next().ok_or(Error::BadFormat)?;
    samples
        .try_reserve_exact(
            frames
                .checked_mul(channels - 1)
                .ok_or(Error::LimitExceeded)?,
        )
        .map_err(|_| Error::LimitExceeded)?;
    for plane in planes {
        samples.extend(plane);
    }
    Ok(Payload {
        rate: rate.into(),
        channels: channels as i64,
        frames: frames as i64,
        samples,
    })
}
