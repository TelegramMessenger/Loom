use crate::Error;
use std::ops::Range;

pub(super) struct Mark {
    pub packets: usize,
    pub granule: i64,
    pub last: bool,
}
pub(super) struct File {
    pub bytes: Vec<u8>,
    pub packets: Vec<Range<usize>>,
    pub marks: Vec<Mark>,
}
const CRC: [[u32; 256]; 8] = {
    let mut table = [[0; 256]; 8];
    let mut i = 0;
    while i < 256 {
        let mut value = (i as u32) << 24;
        let mut bit = 0;
        while bit < 8 {
            value = (value << 1)
                ^ if value & 0x80000000 != 0 {
                    0x04c11db7
                } else {
                    0
                };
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
            table[stage][i] = (old << 8) ^ table[0][(old >> 24) as usize];
            i += 1;
        }
        stage += 1;
    }
    table
};

fn update_crc(mut crc: u32, bytes: &[u8]) -> u32 {
    let (words, tail) = bytes.as_chunks::<8>();
    for &[a, b, c, d, e, f, g, h] in words {
        let [w, x, y, z] = crc.to_be_bytes();
        crc = CRC[7][usize::from(a ^ w)]
            ^ CRC[6][usize::from(b ^ x)]
            ^ CRC[5][usize::from(c ^ y)]
            ^ CRC[4][usize::from(d ^ z)]
            ^ CRC[3][usize::from(e)]
            ^ CRC[2][usize::from(f)]
            ^ CRC[1][usize::from(g)]
            ^ CRC[0][usize::from(h)];
    }
    for &b in tail {
        crc = (crc << 8) ^ CRC[0][usize::from((crc >> 24) as u8 ^ b)];
    }
    crc
}

impl File {
    pub fn parse(input: &[u8]) -> Result<Self, Error> {
        let mut data = input;
        let mut serial = None;
        let mut next = 0u64;
        let mut start = 0;
        let mut inside = false;
        let mut over = false;
        let mut file = Self {
            bytes: Vec::new(),
            packets: Vec::new(),
            marks: Vec::new(),
        };
        file.bytes
            .try_reserve_exact(input.len())
            .map_err(|_| Error::LimitExceeded)?;
        while !data.is_empty() {
            let Some(head) = data
                .first_chunk::<27>()
                .filter(|h| h.starts_with(b"OggS\0"))
            else {
                if over || data.len() >= 27 {
                    break;
                }
                return Err(Error::Truncated);
            };
            let count = usize::from(head[26]);
            let laces = data.get(27..27 + count).ok_or(Error::Truncated)?;
            let length: usize = laces.iter().map(|&n| usize::from(n)).sum();
            let end = 27 + count + length;
            let (page, tail) = data.split_at_checked(end).ok_or(Error::Truncated)?;
            data = tail;
            let body = &page[27 + count..];
            let begun = head[5] & 2 != 0;
            let id = u32::from_le_bytes(head[14..18].try_into().map_err(|_| Error::Truncated)?);
            if serial.is_none() {
                if !begun {
                    return Err(Error::BadMagic);
                }
                if !body.starts_with(b"\x01vorbis") {
                    continue;
                }
                serial = Some(id);
            } else if begun && (over || next > 1) {
                return Err(Error::BadFormat);
            }
            if serial != Some(id) || over {
                continue;
            }
            let crc = update_crc(update_crc(update_crc(0, &page[..22]), &[0; 4]), &page[26..]);
            let expected =
                u32::from_le_bytes(head[22..26].try_into().map_err(|_| Error::Truncated)?);
            let seq = u32::from_le_bytes(head[18..22].try_into().map_err(|_| Error::Truncated)?);
            if crc != expected || u64::from(seq) != next || (head[5] & 1 != 0) != inside {
                return Err(Error::BadFormat);
            }
            next += 1;
            let mut place = file.bytes.len();
            file.bytes.extend_from_slice(body);
            for &size in laces {
                place += usize::from(size);
                inside = size == 255;
                if !inside {
                    if start < place {
                        file.packets
                            .try_reserve(1)
                            .map_err(|_| Error::LimitExceeded)?;
                        file.packets.push(start..place);
                    }
                    start = place;
                }
            }
            let granule = i64::from_le_bytes(head[6..14].try_into().map_err(|_| Error::Truncated)?);
            over = head[5] & 4 != 0;
            if granule != -1 {
                if granule < 0 {
                    return Err(Error::BadFormat);
                }
                file.marks
                    .try_reserve(1)
                    .map_err(|_| Error::LimitExceeded)?;
                file.marks.push(Mark {
                    packets: file.packets.len(),
                    granule,
                    last: over,
                });
            }
        }
        if serial.is_none() {
            return Err(Error::BadMagic);
        }
        if !data.is_empty() && !over {
            return Err(Error::BadFormat);
        }
        Ok(file)
    }
}
