use super::{
    English,
    numbers::plural,
    refused,
    zones::{self, Zone},
};
use loom_runtime::{
    session::Input,
    values::{Error, Result},
};

const MONTHS: [&str; 12] = [
    "January",
    "February",
    "March",
    "April",
    "May",
    "June",
    "July",
    "August",
    "September",
    "October",
    "November",
    "December",
];
const DAYS: [&str; 7] = [
    "Sunday",
    "Monday",
    "Tuesday",
    "Wednesday",
    "Thursday",
    "Friday",
    "Saturday",
];
const GERMAN_MONTHS: [&str; 12] = [
    "Januar",
    "Februar",
    "März",
    "April",
    "Mai",
    "Juni",
    "Juli",
    "August",
    "September",
    "Oktober",
    "November",
    "Dezember",
];
const GERMAN_MONTHS_SHORT: [&str; 12] = [
    "Jan.", "Feb.", "März", "Apr.", "Mai", "Juni", "Juli", "Aug.", "Sept.", "Okt.", "Nov.", "Dez.",
];
const SPANISH_MONTHS: [&str; 12] = [
    "enero",
    "febrero",
    "marzo",
    "abril",
    "mayo",
    "junio",
    "julio",
    "agosto",
    "septiembre",
    "octubre",
    "noviembre",
    "diciembre",
];
const SPANISH_MONTHS_SHORT: [&str; 12] = [
    "ene", "feb", "mar", "abr", "may", "jun", "jul", "ago", "sept", "oct", "nov", "dic",
];
const ITALIAN_MONTHS: [&str; 12] = [
    "gennaio",
    "febbraio",
    "marzo",
    "aprile",
    "maggio",
    "giugno",
    "luglio",
    "agosto",
    "settembre",
    "ottobre",
    "novembre",
    "dicembre",
];
const ITALIAN_MONTHS_SHORT: [&str; 12] = [
    "gen", "feb", "mar", "apr", "mag", "giu", "lug", "ago", "set", "ott", "nov", "dic",
];
const DUTCH_MONTHS: [&str; 12] = [
    "januari",
    "februari",
    "maart",
    "april",
    "mei",
    "juni",
    "juli",
    "augustus",
    "september",
    "oktober",
    "november",
    "december",
];
const DUTCH_MONTHS_SHORT: [&str; 12] = [
    "jan.", "feb.", "mrt.", "apr.", "mei", "jun.", "jul.", "aug.", "sep.", "okt.", "nov.", "dec.",
];
const PORTUGUESE_MONTHS: [&str; 12] = [
    "janeiro",
    "fevereiro",
    "março",
    "abril",
    "maio",
    "junho",
    "julho",
    "agosto",
    "setembro",
    "outubro",
    "novembro",
    "dezembro",
];
const PORTUGUESE_MONTHS_SHORT: [&str; 12] = [
    "jan.", "fev.", "mar.", "abr.", "mai.", "jun.", "jul.", "ago.", "set.", "out.", "nov.", "dez.",
];
const RUSSIAN_MONTHS: [&str; 12] = [
    "января",
    "февраля",
    "марта",
    "апреля",
    "мая",
    "июня",
    "июля",
    "августа",
    "сентября",
    "октября",
    "ноября",
    "декабря",
];
const RUSSIAN_MONTHS_SHORT: [&str; 12] = [
    "янв.",
    "февр.",
    "мар.",
    "апр.",
    "май",
    "июн.",
    "июл.",
    "авг.",
    "сент.",
    "окт.",
    "нояб.",
    "дек.",
];
const UKRAINIAN_MONTHS: [&str; 12] = [
    "січня",
    "лютого",
    "березня",
    "квітня",
    "травня",
    "червня",
    "липня",
    "серпня",
    "вересня",
    "жовтня",
    "листопада",
    "грудня",
];
const UKRAINIAN_MONTHS_SHORT: [&str; 12] = [
    "січ.",
    "лют.",
    "бер.",
    "квіт.",
    "трав.",
    "черв.",
    "лип.",
    "серп.",
    "вер.",
    "жовт.",
    "лист.",
    "груд.",
];
const JAPANESE_MONTHS: [&str; 12] = [
    "1月", "2月", "3月", "4月", "5月", "6月", "7月", "8月", "9月", "10月", "11月", "12月",
];
const HUNGARIAN_MONTHS: [&str; 12] = [
    "január",
    "február",
    "március",
    "április",
    "május",
    "június",
    "július",
    "augusztus",
    "szeptember",
    "október",
    "november",
    "december",
];
const HUNGARIAN_MONTHS_SHORT: [&str; 12] = [
    "jan.", "febr.", "márc.", "ápr.", "máj.", "jún.", "júl.", "aug.", "szept.", "okt.", "nov.",
    "dec.",
];
const GERMAN_DAYS: [&str; 7] = [
    "Sonntag",
    "Montag",
    "Dienstag",
    "Mittwoch",
    "Donnerstag",
    "Freitag",
    "Samstag",
];
const GERMAN_DAYS_SHORT: [&str; 7] = ["So.", "Mo.", "Di.", "Mi.", "Do.", "Fr.", "Sa."];
const SPANISH_DAYS: [&str; 7] = [
    "domingo",
    "lunes",
    "martes",
    "miércoles",
    "jueves",
    "viernes",
    "sábado",
];
const SPANISH_DAYS_SHORT: [&str; 7] = ["dom", "lun", "mar", "mié", "jue", "vie", "sáb"];
const ITALIAN_DAYS: [&str; 7] = [
    "domenica",
    "lunedì",
    "martedì",
    "mercoledì",
    "giovedì",
    "venerdì",
    "sabato",
];
const ITALIAN_DAYS_SHORT: [&str; 7] = ["dom", "lun", "mar", "mer", "gio", "ven", "sab"];
const DUTCH_DAYS: [&str; 7] = [
    "zondag",
    "maandag",
    "dinsdag",
    "woensdag",
    "donderdag",
    "vrijdag",
    "zaterdag",
];
const DUTCH_DAYS_SHORT: [&str; 7] = ["zo.", "ma.", "di.", "wo.", "do.", "vr.", "za."];
const PORTUGUESE_DAYS: [&str; 7] = [
    "domingo",
    "segunda-feira",
    "terça-feira",
    "quarta-feira",
    "quinta-feira",
    "sexta-feira",
    "sábado",
];
const PORTUGUESE_DAYS_SHORT: [&str; 7] = ["dom.", "seg.", "ter.", "qua.", "qui.", "sex.", "sáb."];
const RUSSIAN_DAYS: [&str; 7] = [
    "воскресенье",
    "понедельник",
    "вторник",
    "среда",
    "четверг",
    "пятница",
    "суббота",
];
const RUSSIAN_DAYS_SHORT: [&str; 7] = ["вс", "пн", "вт", "ср", "чт", "пт", "сб"];
const UKRAINIAN_DAYS: [&str; 7] = [
    "неділя",
    "понеділок",
    "вівторок",
    "середа",
    "четвер",
    "пʼятниця",
    "субота",
];
const UKRAINIAN_DAYS_SHORT: [&str; 7] = ["нд", "пн", "вт", "ср", "чт", "пт", "сб"];
const JAPANESE_DAYS: [&str; 7] = [
    "日曜日",
    "月曜日",
    "火曜日",
    "水曜日",
    "木曜日",
    "金曜日",
    "土曜日",
];
const JAPANESE_DAYS_SHORT: [&str; 7] = ["日", "月", "火", "水", "木", "金", "土"];
const HUNGARIAN_DAYS: [&str; 7] = [
    "vasárnap",
    "hétfő",
    "kedd",
    "szerda",
    "csütörtök",
    "péntek",
    "szombat",
];
const HUNGARIAN_DAYS_SHORT: [&str; 7] = ["V", "H", "K", "Sze", "Cs", "P", "Szo"];
const EPOCH: f64 = 978_307_200.0;
const FIRST: i64 = -12_212_553_600;
const OLDEST: i64 = -62_135_769_600;
const GREGORIAN: i64 = -141_427;

#[derive(Clone, Copy, Debug, PartialEq)]
pub(super) enum DateLocale {
    English(English),
    German,
    Spanish,
    Italian,
    Dutch,
    Portuguese,
    Russian,
    Ukrainian,
    Japanese,
    Hungarian,
}

impl From<English> for DateLocale {
    fn from(value: English) -> Self {
        Self::English(value)
    }
}

impl DateLocale {
    pub(super) fn named(name: &str) -> Option<Self> {
        let name = name.split('.').next().unwrap_or(name).replace('-', "_");
        match name.as_str() {
            "de" | "de_DE" => Some(Self::German),
            "es" | "es_ES" => Some(Self::Spanish),
            "it" | "it_IT" => Some(Self::Italian),
            "nl" | "nl_NL" => Some(Self::Dutch),
            "pt" | "pt_BR" => Some(Self::Portuguese),
            "ru" | "ru_RU" => Some(Self::Russian),
            "uk" | "uk_UA" => Some(Self::Ukrainian),
            "ja" | "ja_JP" => Some(Self::Japanese),
            "hu" | "hu_HU" => Some(Self::Hungarian),
            _ => English::named(&name).map(Self::English),
        }
    }

    fn day_first(self) -> bool {
        !matches!(
            self,
            Self::English(English::American) | Self::Japanese | Self::Hungarian
        )
    }

    fn year_first(self) -> bool {
        matches!(self, Self::Japanese | Self::Hungarian)
    }

    fn half_day(self) -> bool {
        matches!(self, Self::English(english) if english.half_day())
    }

    fn date_separator(self) -> &'static str {
        match self {
            Self::German | Self::Russian | Self::Ukrainian | Self::Hungarian => ".",
            Self::Dutch => "-",
            _ => "/",
        }
    }

    fn month(self, month: usize, width: usize) -> String {
        if matches!(self, Self::Japanese) {
            return if width <= 2 {
                format!("{month:02}")
            } else {
                JAPANESE_MONTHS[month - 1].to_owned()
            };
        }
        if width <= 2 {
            return format!("{month:0width$}");
        }
        if matches!(self, Self::English(_)) {
            let value = MONTHS[month - 1];
            return match width {
                3 => value[..3].to_owned(),
                5 => value[..1].to_owned(),
                _ => value.to_owned(),
            };
        }
        let names = match self {
            Self::English(_) => unreachable!(),
            Self::German => {
                if width == 3 {
                    &GERMAN_MONTHS_SHORT
                } else {
                    &GERMAN_MONTHS
                }
            }
            Self::Spanish => {
                if width == 3 {
                    &SPANISH_MONTHS_SHORT
                } else {
                    &SPANISH_MONTHS
                }
            }
            Self::Italian => {
                if width == 3 {
                    &ITALIAN_MONTHS_SHORT
                } else {
                    &ITALIAN_MONTHS
                }
            }
            Self::Dutch => {
                if width == 3 {
                    &DUTCH_MONTHS_SHORT
                } else {
                    &DUTCH_MONTHS
                }
            }
            Self::Portuguese => {
                if width == 3 {
                    &PORTUGUESE_MONTHS_SHORT
                } else {
                    &PORTUGUESE_MONTHS
                }
            }
            Self::Russian => {
                if width == 3 {
                    &RUSSIAN_MONTHS_SHORT
                } else {
                    &RUSSIAN_MONTHS
                }
            }
            Self::Ukrainian => {
                if width == 3 {
                    &UKRAINIAN_MONTHS_SHORT
                } else {
                    &UKRAINIAN_MONTHS
                }
            }
            Self::Japanese => unreachable!(),
            Self::Hungarian => {
                if width == 3 {
                    &HUNGARIAN_MONTHS_SHORT
                } else {
                    &HUNGARIAN_MONTHS
                }
            }
        };
        let value = names[month - 1];
        if width == 5 {
            value.chars().next().unwrap_or_default().to_string()
        } else {
            value.to_owned()
        }
    }

    fn weekday(self, weekday: usize, width: usize) -> String {
        if matches!(self, Self::English(_)) {
            let value = DAYS[weekday];
            return match width {
                1..=3 => value[..3].to_owned(),
                5 => value[..1].to_owned(),
                6 => value[..2].to_owned(),
                _ => value.to_owned(),
            };
        }
        let names = match self {
            Self::English(_) => unreachable!(),
            Self::German => {
                if width <= 3 {
                    &GERMAN_DAYS_SHORT
                } else {
                    &GERMAN_DAYS
                }
            }
            Self::Spanish => {
                if width <= 3 {
                    &SPANISH_DAYS_SHORT
                } else {
                    &SPANISH_DAYS
                }
            }
            Self::Italian => {
                if width <= 3 {
                    &ITALIAN_DAYS_SHORT
                } else {
                    &ITALIAN_DAYS
                }
            }
            Self::Dutch => {
                if width <= 3 {
                    &DUTCH_DAYS_SHORT
                } else {
                    &DUTCH_DAYS
                }
            }
            Self::Portuguese => {
                if width <= 3 {
                    &PORTUGUESE_DAYS_SHORT
                } else {
                    &PORTUGUESE_DAYS
                }
            }
            Self::Russian => {
                if width <= 3 {
                    &RUSSIAN_DAYS_SHORT
                } else {
                    &RUSSIAN_DAYS
                }
            }
            Self::Ukrainian => {
                if width <= 3 {
                    &UKRAINIAN_DAYS_SHORT
                } else {
                    &UKRAINIAN_DAYS
                }
            }
            Self::Japanese => {
                if width <= 3 {
                    &JAPANESE_DAYS_SHORT
                } else {
                    &JAPANESE_DAYS
                }
            }
            Self::Hungarian => {
                if width <= 3 {
                    &HUNGARIAN_DAYS_SHORT
                } else {
                    &HUNGARIAN_DAYS
                }
            }
        };
        let value = names[weekday];
        match width {
            5 => value.chars().next().unwrap_or_default().to_string(),
            6 => value.chars().take(2).collect(),
            _ => value.to_owned(),
        }
    }
}

#[derive(Clone, Copy)]
pub(super) struct ShortTime(DateLocale);

impl ShortTime {
    pub(super) fn named(name: &str) -> Option<Self> {
        DateLocale::named(name).map(Self)
    }

    pub(super) fn write(self, hour: i64, minute: i64) -> Result<String> {
        let seconds = hour * 3_600 + minute * 60;
        let pattern = style("time", self.0).unwrap_or_default();
        Moment::new(seconds as f64, &Zone::Fixed(0))?.pattern(&pattern, self.0)
    }
}

pub(super) struct Moment {
    pub(super) days: i64,
    year: i64,
    month: i64,
    day: i64,
    ordinal: i64,
    weekday: i64,
    second: i64,
    millis: i64,
    offset: i64,
}

pub(super) fn whole(seconds: f64) -> i64 {
    ((seconds - EPOCH).floor() + EPOCH) as i64
}

pub(super) fn checked(local: i64) -> Result<i64> {
    since(local, FIRST)
}

fn since(local: i64, first: i64) -> Result<i64> {
    if local < first {
        return Err(Error::Unsupported("Foundation historical calendar"));
    }
    Ok(local)
}

fn date(day: i64) -> (i64, i64, i64) {
    if day < GREGORIAN {
        zones::julian(day)
    } else {
        zones::civil(day)
    }
}

pub(super) fn day(year: i64, month: i64, day: i64) -> Result<Option<i64>> {
    let named = (year, month, day);
    let at = if named < (1582, 10, 15) {
        zones::julian_days(year, month, day)
    } else {
        zones::days(year, month, day)
    };
    since(at * 86_400, OLDEST)?;
    Ok((date(at) == named).then_some(at))
}

impl Moment {
    pub(super) fn new(seconds: f64, zone: &Zone) -> Result<Self> {
        let millis = (seconds * 1000.0 + 0.5).floor() as i64;
        let at = millis.div_euclid(1000);
        let offset = zone.offset(at);
        let local = since(at + offset, OLDEST)?;
        let days = local.div_euclid(86_400);
        let (year, month, day) = date(days);
        let old = year - 1;
        let start = if year > 1582 {
            zones::days(year, 1, 1)
        } else {
            old * 365 + old / 4 - 719_164
        };
        Ok(Self {
            days,
            year,
            month,
            day,
            ordinal: days - start + 1,
            weekday: (days + 4).rem_euclid(7),
            second: local.rem_euclid(86_400),
            millis: millis.rem_euclid(1000),
            offset,
        })
    }

    pub(super) fn parts(&self) -> [(&'static str, Input<'static>); 8] {
        [
            ("year", self.year),
            ("month", self.month),
            ("day", self.day),
            ("hour", self.second / 3_600),
            ("minute", self.second / 60 % 60),
            ("second", self.second % 60),
            ("weekday", self.weekday + 1),
            ("tzOffset", self.offset),
        ]
        .map(|(name, number)| (name, Input::Int(number)))
    }

    fn shift(&self, width: usize) -> String {
        let seconds = self.offset.abs();
        let (hours, minutes, seconds) = (seconds / 3_600, seconds / 60 % 60, seconds % 60);
        let sign = if self.offset < 0 { '-' } else { '+' };
        let colon = if width % 2 == 1 { ":" } else { "" };
        let mut text = format!("{sign}{hours:02}");
        if width > 1 || minutes > 0 {
            text.push_str(&format!(
                "{}{minutes:02}",
                if width > 1 { colon } else { "" }
            ));
        }
        if width > 3 && seconds > 0 {
            text.push_str(&format!("{colon}{seconds:02}"));
        }
        text
    }

    fn field(&self, letter: char, width: usize, locale: DateLocale) -> Result<String> {
        let hour = self.second / 3_600;
        let number = |n: i64| Ok(format!("{n:0width$}"));
        let text = match (letter, width) {
            ('G', 1..=3) => "AD",
            ('G', 4) => "Anno Domini",
            ('G', 5) => "A",
            ('y', 2) => return number(self.year % 100),
            ('y' | 'u', _) => return number(self.year),
            ('Q' | 'q', 1 | 2) => return number((self.month + 2) / 3),
            ('Q' | 'q', 3) => return Ok(format!("Q{}", (self.month + 2) / 3)),
            ('M' | 'L', 1 | 2) => return number(self.month),
            ('d', _) => return number(self.day),
            ('D', _) => return number(self.ordinal),
            ('e' | 'c', 1 | 2) => {
                let first = i64::from(locale.day_first());
                return number((self.weekday + 7 - first) % 7 + 1);
            }
            ('M' | 'L', 3..=5) => return Ok(locale.month(self.month as usize, width)),
            ('E', 1..=6) | ('e' | 'c', 3..=6) => {
                return Ok(locale.weekday(self.weekday as usize, width));
            }
            ('a', 1..=5) => match (width, locale, hour < 12) {
                (5, _, true) => "a",
                (5, _, false) => "p",
                (_, DateLocale::English(English::British), true) => "am",
                (_, DateLocale::English(English::British), false) => "pm",
                (_, DateLocale::Japanese, true) => "午前",
                (_, DateLocale::Japanese, false) => "午後",
                (_, _, true) => "AM",
                (_, _, false) => "PM",
            },
            ('h', _) => return number((hour + 11) % 12 + 1),
            ('H', _) => return number(hour),
            ('K', _) => return number(hour % 12),
            ('k', _) => return number(if hour == 0 { 24 } else { hour }),
            ('m', _) => return number(self.second / 60 % 60),
            ('s', _) => return number(self.second % 60),
            ('S', _) => return Ok(format!("{:0<width$.width$}", format!("{:03}", self.millis))),
            ('X', 1..=5) | ('Z', 5) if self.offset == 0 => "Z",
            ('X' | 'x', 1..=5) => return Ok(self.shift(width)),
            ('Z', 1..=3) => return Ok(self.shift(4)),
            ('Z', 5) => return Ok(self.shift(5)),
            _ => return refused(),
        };
        Ok(text.to_owned())
    }

    pub(super) fn pattern<L: Into<DateLocale>>(&self, pattern: &str, locale: L) -> Result<String> {
        let locale = locale.into();
        let mut made = String::new();
        let mut quoted = false;
        let mut rest = pattern.chars().peekable();
        while let Some(c) = rest.next() {
            if c == '\'' {
                if rest.next_if_eq(&'\'').is_some() {
                    made.push(c);
                } else {
                    quoted = !quoted;
                }
            } else if quoted || !c.is_ascii_alphabetic() {
                made.push(c);
            } else {
                let mut width = 1;
                while rest.next_if_eq(&c).is_some() {
                    width += 1;
                }
                made.push_str(&self.field(c, width, locale)?);
            }
        }
        Ok(made)
    }

    pub(super) fn iso(&self, fraction: bool) -> String {
        let (hour, minute, second) = (self.second / 3_600, self.second / 60 % 60, self.second % 60);
        let mut made = format!(
            "{:04}-{:02}-{:02}T{hour:02}:{minute:02}:{second:02}",
            self.year, self.month, self.day
        );
        if fraction {
            made.push_str(&format!(".{:03}", self.millis));
        }
        if self.offset == 0 {
            made.push('Z');
        } else {
            made.push_str(&self.shift(5));
        }
        made
    }
}

pub(super) fn style<L: Into<DateLocale>>(name: &str, locale: L) -> Option<String> {
    let locale = locale.into();
    let (date, time) = match name {
        "short" => ("short", ""),
        "medium" => ("medium", ""),
        "long" => ("long", ""),
        "full" => ("full", ""),
        "time" => ("", "m"),
        "dateTime" => ("medium", "m"),
        "shortDateTime" => ("short", "m"),
        "longDateTime" => ("long", "m"),
        "mediumDateTime" | "dateTimeSeconds" => ("medium", "s"),
        _ => return None,
    };
    let day = match locale {
        DateLocale::English(english) => match (date, english.day_first()) {
            ("short", false) => "M/d/yy",
            ("medium", false) => "MMM d, y",
            ("long", false) => "MMMM d, y",
            ("full", false) => "EEEE, MMMM d, y",
            ("short", true) => "dd/MM/y",
            ("medium", true) => "d MMM y",
            ("long", true) => "d MMMM y",
            ("full", true) => "EEEE, d MMMM y",
            _ => "",
        },
        DateLocale::German => match date {
            "short" => "dd.MM.yy",
            "medium" => "dd.MM.y",
            "long" => "d. MMMM y",
            "full" => "EEEE, d. MMMM y",
            _ => "",
        },
        DateLocale::Spanish => match date {
            "short" => "d/M/yy",
            "medium" => "d MMM y",
            "long" => "d 'de' MMMM 'de' y",
            "full" => "EEEE, d 'de' MMMM 'de' y",
            _ => "",
        },
        DateLocale::Italian => match date {
            "short" => "dd/MM/yy",
            "medium" => "d MMM y",
            "long" => "d MMMM y",
            "full" => "EEEE d MMMM y",
            _ => "",
        },
        DateLocale::Dutch => match date {
            "short" => "dd-MM-y",
            "medium" => "d MMM y",
            "long" => "d MMMM y",
            "full" => "EEEE d MMMM y",
            _ => "",
        },
        DateLocale::Portuguese => match date {
            "short" => "dd/MM/y",
            "medium" => "d 'de' MMM 'de' y",
            "long" => "d 'de' MMMM 'de' y",
            "full" => "EEEE, d 'de' MMMM 'de' y",
            _ => "",
        },
        DateLocale::Russian => match date {
            "short" => "dd.MM.y",
            "medium" => "d MMM y 'г.'",
            "long" => "d MMMM y 'г.'",
            "full" => "EEEE, d MMMM y 'г.'",
            _ => "",
        },
        DateLocale::Ukrainian => match date {
            "short" => "dd.MM.yy",
            "medium" => "d MMM y 'р.'",
            "long" => "d MMMM y 'р.'",
            "full" => "EEEE, d MMMM y 'р.'",
            _ => "",
        },
        DateLocale::Japanese => match date {
            "short" | "medium" => "y/MM/dd",
            "long" => "y年M月d日",
            "full" => "y年M月d日EEEE",
            _ => "",
        },
        DateLocale::Hungarian => match date {
            "short" => "y. MM. dd.",
            "medium" => "y. MMM d.",
            "long" => "y. MMMM d.",
            "full" => "y. MMMM d., EEEE",
            _ => "",
        },
    };
    let clock = match (time, locale.half_day()) {
        ("m", true) => "h:mm\u{202f}a",
        ("s", true) => "h:mm:ss\u{202f}a",
        ("m", false)
            if matches!(
                locale,
                DateLocale::Spanish | DateLocale::Japanese | DateLocale::Hungarian
            ) =>
        {
            "H:mm"
        }
        ("s", false)
            if matches!(
                locale,
                DateLocale::Spanish | DateLocale::Japanese | DateLocale::Hungarian
            ) =>
        {
            "H:mm:ss"
        }
        ("m", false) => "HH:mm",
        ("s", false) => "HH:mm:ss",
        _ => "",
    };
    let between = if date.is_empty() || time.is_empty() {
        ""
    } else {
        match locale {
            DateLocale::English(_) => {
                if date == "short" {
                    ", "
                } else {
                    " 'at' "
                }
            }
            DateLocale::Japanese | DateLocale::Hungarian => " ",
            _ => ", ",
        }
    };
    Some(format!("{day}{between}{clock}"))
}

#[derive(Default)]
struct Fields {
    year: usize,
    month: usize,
    day: usize,
    weekday: usize,
    hour: usize,
    half: bool,
    minute: usize,
    second: usize,
    marker: usize,
}

impl Fields {
    fn read(template: &str, locale: DateLocale) -> Result<Self> {
        let mut fields = Self::default();
        let mut rest = template.chars().peekable();
        while let Some(c) = rest.next() {
            if !c.is_ascii_alphabetic() {
                continue;
            }
            let mut width = 1;
            while rest.next_if_eq(&c).is_some() {
                width += 1;
            }
            let (slot, width) = match (c, width) {
                ('y' | 'Y', 1..=5) => (&mut fields.year, width),
                ('M' | 'L', 1..=5) => (&mut fields.month, width),
                ('d', 1 | 2) => (&mut fields.day, width),
                ('E', 1..=3) => (&mut fields.weekday, 3),
                ('E', 4..=6) => (&mut fields.weekday, width),
                ('h' | 'H' | 'j', 1 | 2) => {
                    fields.half = c == 'h' || c == 'j' && locale.half_day();
                    (
                        &mut fields.hour,
                        if c == 'j' && width == 2 { 3 } else { width },
                    )
                }
                ('m', 1 | 2) => (&mut fields.minute, width),
                ('s', 1 | 2) => (&mut fields.second, width),
                ('a', 1) => (&mut fields.marker, 1),
                _ => return refused(),
            };
            if *slot != 0 {
                return refused();
            }
            *slot = width;
        }
        Ok(fields)
    }

    fn date(&self, locale: DateLocale) -> Result<String> {
        let year = "y".repeat(self.year);
        let month = "M".repeat(self.month);
        let day = "d".repeat(self.day);
        let weekday = "E".repeat(self.weekday);
        let named = self.month > 2;
        let first = locale.day_first();
        let separator = locale.date_separator();
        if self.year > 0 && self.month > 0 && self.day > 0 && locale.year_first() {
            let body = if matches!(locale, DateLocale::Japanese) && named {
                format!("{year}年{month}月{day}日")
            } else if matches!(locale, DateLocale::Japanese) {
                format!("{year}/{month}/{day}")
            } else if named {
                format!("{year}. {month} {day}.")
            } else {
                format!("{year}. {month}. {day}.")
            };
            return Ok(if self.weekday == 0 {
                body
            } else if matches!(locale, DateLocale::Japanese) {
                format!("{body}{weekday}")
            } else {
                format!("{body}, {weekday}")
            });
        }
        let body = match (self.year, self.month, self.day) {
            (0, 0, 0) => return Ok(weekday.replace('E', "c")),
            (0, 0, _) if self.weekday > 0 => return Ok(format!("{weekday} {day}")),
            (0, 0, _) => day,
            _ if self.day == 0 && self.weekday > 0 => return refused(),
            (_, 0, 0) => year,
            (_, 0, _) => return refused(),
            (0, _, 0) => month.replace('M', "L"),
            (_, _, 0) if named => format!("{month} {year}"),
            (_, _, 0) if first => format!("MM{separator}{year}"),
            (_, _, 0) => format!("{month}{separator}{year}"),
            (0, _, _) if named && first => format!("{day} {month}"),
            (0, _, _) if named => format!("{month} {day}"),
            _ if named && first => format!("{day} {month} {year}"),
            _ if named => format!("{month} {day}, {year}"),
            _ if first && self.weekday == 0 && self.month != self.day => return refused(),
            (0, _, _) if first => format!("dd{separator}MM"),
            (0, _, _) => format!("{month}{separator}{day}"),
            _ if first => format!("dd{separator}MM{separator}{year}"),
            _ => format!("{month}{separator}{day}{separator}{year}"),
        };
        let comma = if locale == DateLocale::English(English::British) && self.year == 0 {
            " "
        } else {
            ", "
        };
        Ok(match self.weekday {
            0 => body,
            _ => format!("{weekday}{comma}{body}"),
        })
    }

    fn time(&self) -> Result<String> {
        let hour = if self.half {
            "h"
        } else if self.hour == 1 {
            "H"
        } else {
            "HH"
        };
        let marker = if self.half { "\u{202f}a" } else { "" };
        Ok(match (self.hour, self.minute, self.second) {
            (0, 0, 0) => "a".repeat(self.marker),
            (0, ..) if self.marker > 0 => return refused(),
            (0, _, 0) => "m".to_owned(),
            (0, 0, _) => "s".to_owned(),
            (0, ..) => "mm:ss".to_owned(),
            (3, 0, 0) if self.half => format!("{hour}\u{202f}aaaa"),
            (_, 0, 0) => format!("{hour}{marker}"),
            (_, 0, _) => return refused(),
            (_, _, 0) => format!("{hour}:mm{marker}"),
            _ => format!("{hour}:mm:ss{marker}"),
        })
    }
}

pub(super) fn template(template: &str, locale: DateLocale) -> Result<String> {
    let fields = Fields::read(template, locale)?;
    let mut date = fields.date(locale)?;
    let time = fields.time()?;
    let between = if date.is_empty() || time.is_empty() {
        ""
    } else if (fields.year, fields.month, fields.day) == (0, 0, 0)
        && fields.hour > 0
        && fields.minute > 0
    {
        date = date.replace('c', "E");
        " "
    } else if matches!(fields.month, 3 | 4) {
        " 'at' "
    } else {
        ", "
    };
    Ok(format!("{date}{between}{time}"))
}

pub(super) fn relative(seconds: f64, reference: f64, zone: &Zone) -> Result<String> {
    let (to, from) = (whole(seconds), whole(reference));
    let span = seconds - reference;
    let forward = span >= 0.0;
    let local = checked(from + zone.offset(from))?;
    let target = checked(to + zone.offset(to))?;
    let clock = local.rem_euclid(86_400);
    let start = local.div_euclid(86_400);
    let end = target.div_euclid(86_400);
    let (year, month, day) = zones::civil(start);
    let direction = if forward { 1 } else { -1 };
    let fraction = reference - from as f64;
    let reached = |day: i64| {
        let at = zone.instant(day * 86_400 + clock) as f64 + fraction;
        if forward {
            at <= seconds
        } else {
            at >= seconds
        }
    };
    let months = |count: i64| {
        let index = year * 12 + month - 1 + direction * count;
        let (year, month) = (index.div_euclid(12), index.rem_euclid(12) + 1);
        zones::days(year, month, day.min(zones::length(year, month)))
    };
    let (last_year, last_month, _) = zones::civil(end);
    let apart = ((last_year - year) * 12 + last_month - month).abs();
    let count = (apart.saturating_sub(1)..=apart)
        .rev()
        .find(|&count| count >= 0 && reached(months(count)))
        .unwrap_or(0);
    let apart = (end - start).abs();
    let days = (apart.saturating_sub(1)..=apart)
        .rev()
        .find(|&count| count >= 0 && reached(start + direction * count))
        .unwrap_or(0);
    let left = span.abs() as i64;
    let (count, unit) = [
        (count / 12, "year"),
        (count, "month"),
        (days / 7, "week"),
        (days, "day"),
        (left / 3_600, "hour"),
        (left / 60, "minute"),
    ]
    .into_iter()
    .find(|&(count, _)| count > 0)
    .unwrap_or((left, "second"));
    let text = plural(count, unit);
    Ok(if forward || count == 0 {
        format!("in {text}")
    } else {
        format!("{text} ago")
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn named_locales_match_foundation_date_styles() {
        let moment = Moment::new(1_710_498_030., &Zone::Fixed(10_800)).unwrap();
        for (name, short, medium, long, full) in [
            (
                "de_DE",
                "15.03.24",
                "15.03.2024",
                "15. März 2024",
                "Freitag, 15. März 2024",
            ),
            (
                "es_ES",
                "15/3/24",
                "15 mar 2024",
                "15 de marzo de 2024",
                "viernes, 15 de marzo de 2024",
            ),
            (
                "it_IT",
                "15/03/24",
                "15 mar 2024",
                "15 marzo 2024",
                "venerdì 15 marzo 2024",
            ),
            (
                "nl_NL",
                "15-03-2024",
                "15 mrt. 2024",
                "15 maart 2024",
                "vrijdag 15 maart 2024",
            ),
            (
                "pt_BR",
                "15/03/2024",
                "15 de mar. de 2024",
                "15 de março de 2024",
                "sexta-feira, 15 de março de 2024",
            ),
            (
                "ru_RU",
                "15.03.2024",
                "15 мар. 2024 г.",
                "15 марта 2024 г.",
                "пятница, 15 марта 2024 г.",
            ),
            (
                "uk_UA",
                "15.03.24",
                "15 бер. 2024 р.",
                "15 березня 2024 р.",
                "пʼятниця, 15 березня 2024 р.",
            ),
            (
                "ja_JP",
                "2024/03/15",
                "2024/03/15",
                "2024年3月15日",
                "2024年3月15日金曜日",
            ),
            (
                "hu_HU",
                "2024. 03. 15.",
                "2024. márc. 15.",
                "2024. március 15.",
                "2024. március 15., péntek",
            ),
        ] {
            let locale = DateLocale::named(name).unwrap();
            for (style_name, expected) in [
                ("short", short),
                ("medium", medium),
                ("long", long),
                ("full", full),
            ] {
                let pattern = style(style_name, locale).unwrap();
                assert_eq!(
                    moment.pattern(&pattern, locale).unwrap(),
                    expected,
                    "{name} {style_name}"
                );
            }
            assert!(!locale.half_day(), "{name}");
        }
    }

    #[test]
    fn named_locales_keep_short_time_padding_and_aliases() {
        for (name, expected) in [
            ("de_DE", "13:20"),
            ("es_ES", "13:20"),
            ("it_IT", "13:20"),
            ("nl_NL", "13:20"),
            ("pt_BR", "13:20"),
            ("ru_RU", "13:20"),
            ("uk_UA", "13:20"),
            ("ja_JP", "13:20"),
            ("hu_HU", "13:20"),
        ] {
            assert_eq!(
                ShortTime::named(name).unwrap().write(13, 20).unwrap(),
                expected,
                "{name}"
            );
            assert!(
                DateLocale::named(&format!("{name}.UTF-8")).is_some(),
                "{name}"
            );
            assert!(
                DateLocale::named(&name.replace('_', "-")).is_some(),
                "{name}"
            );
        }
        assert!(DateLocale::named("de_CH").is_none());
        assert!(DateLocale::named("pt_PT").is_none());
    }

    #[test]
    fn english_abbreviations_and_date_pattern_skeleton_stay_unchanged() {
        let moment = Moment::new(1_710_498_030., &Zone::Fixed(10_800)).unwrap();
        let locale = DateLocale::English(English::American);
        assert_eq!(
            moment
                .pattern(&style("medium", locale).unwrap(), locale)
                .unwrap(),
            "Mar 15, 2024"
        );
        assert_eq!(
            moment
                .pattern(&style("full", locale).unwrap(), locale)
                .unwrap(),
            "Friday, March 15, 2024"
        );
        assert_eq!(template("MdY", DateLocale::Russian).unwrap(), "dd.MM.y");
        assert_eq!(template("j", DateLocale::Spanish).unwrap(), "H");
        assert_eq!(template("jj", DateLocale::Japanese).unwrap(), "HH");
    }
}
