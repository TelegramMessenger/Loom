import { characters, utf8Count, utf16Count, parseDouble, doubleText, rounded, format, toFixed, referenceDate, clock as wallClock } from './swift.js';
import { Value, K } from './Value.js';
import { DispatchQueue, DispatchTime, DispatchWorkItem } from './dispatch.js';
import { LoomEnvironmentDefaults } from './Expr.js';
import { LoomLibrary, LoomFunction, LoomAccess } from './Library.js';
import { LoomSpringCurve, LoomTiming, LoomTimingCurve, LoomKeyframes } from './Motion.js';
import { LoomTraceClock } from './TraceClock.js';
import { Foundation, characterRangeOf } from './StandardLibrary.js';
import { LoomLocaleFormatters } from './FormatBuiltins.js';
import { LoomTextMeasure } from './TextMeasure.js';
import { LoomTextDirection } from './TextDirection.js';

function fn(name, parameters, o) {
    return new LoomFunction(name, parameters, o.parameterTypes ?? [], o.optional ?? 0, o.kind ?? LoomFunction.Kind.pure, o.access ?? LoomAccess.public,
        o.returnType ?? null, o.permission ?? null, o.example ?? null, null, o.summary);
}

const libraries = new Map();
function library(key, make) {
    let made = libraries.get(key);
    if (made === undefined) {
        made = make();
        libraries.set(key, made);
    }
    return made;
}

class Currency {
    constructor(symbol, thousands, decimal, left, space, digits) {
        this.symbol = symbol;
        this.thousands = thousands;
        this.decimal = decimal;
        this.left = left;
        this.space = space;
        this.digits = digits;
        let factor = 1;
        for (let i = 0; i < digits; i++) factor *= 10;
        this.unit = factor;
    }

    clone() { return new Currency(this.symbol, this.thousands, this.decimal, this.left, this.space, this.digits); }

    equals(o) {
        return o instanceof Currency && o.symbol === this.symbol && o.thousands === this.thousands && o.decimal === this.decimal &&
            o.left === this.left && o.space === this.space && o.digits === this.digits;
    }
}

const defaultCurrency = new Currency('$', ',', '.', true, false, 2);
const byteUnits = ['B', 'KB', 'MB', 'GB', 'TB'];
const percentFormats = ['%.0f%%', '%.1f%%', '%.2f%%', '%.3f%%', '%.4f%%'];

let grouping = null;
let dateTimeFormatter = null;
let timeFormatter = null;
let dayFormatter = null;

function environmentValue(environment, name) {
    if (environment == null) return null;
    if (environment instanceof Map) return environment.get(name) ?? null;
    return environment[name] ?? null;
}

function isASCII(text) { return !/[^\x00-\x7f]/.test(text); }

function roundedToNearestOrEven(d) {
    const r = rounded(d, 'toNearestOrEven');
    return r === 0 && (d < 0 || Object.is(d, -0)) ? -0 : r;
}

function lastCharacter(text) {
    const tail = text.length > 256 ? text.slice(-256) : text;
    const chars = characters(tail);
    const last = chars[chars.length - 1];
    if (last.length === tail.length && tail.length !== text.length) {
        const all = characters(text);
        return all[all.length - 1];
    }
    return last;
}

function isAsciiDigitCharacter(ch) { return ch.length === 1 && ch >= '0' && ch <= '9'; }

const emojiPattern = /\p{Emoji}/u;
const emojiPresentationPattern = /\p{Emoji_Presentation}/u;
const emojiModifierPattern = /^\p{Emoji_Modifier}$/u;
const emojiModifierBasePattern = /^\p{Emoji_Modifier_Base}$/u;

function intlLocaleTag(identifier) {
    const id = String(identifier ?? '').split('@')[0].replace(/_/g, '-');
    if (id.length === 0 || id.toLowerCase() === 'root') return 'en';
    if (id.toLowerCase() === 'en-us-posix') return 'en-US';
    try { return Intl.getCanonicalLocales(id)[0] ?? 'en'; } catch { return 'en'; }
}

export class LoomStandardLibrary {
    static Currency = Currency;

    static get format() {
        return library('format', () => new LoomLibrary("format", "Formatting numbers, sizes, durations and the names of languages, regions and scripts. Pure and available to every document.", null, null, [
            fn("bytes", ["count"], { parameterTypes: ["number"], returnType: "string?", example: "format.bytes(1536)", summary: "A byte count as B, KB, MB, GB or TB with one decimal: format.bytes(1536) is \"1.5 KB\"." }),
            fn("duration", ["seconds"], { parameterTypes: ["number"], returnType: "string?", example: "format.duration(65)", summary: "Seconds as m:ss or h:mm:ss: format.duration(65) is \"1:05\"." }),
            fn("number", ["value"], { parameterTypes: ["number"], returnType: "string?", example: "format.number(1234567)", summary: "An integer grouped the way the current locale writes it: format.number(1234567) is \"1,234,567\" in English." }),
            fn("percent", ["fraction", "digits"], { parameterTypes: ["number", "int"], optional: 1, returnType: "string?", example: "format.percent(0.256, 1)", summary: "A 0…1 fraction as a percentage: format.percent(0.256) is \"26%\", format.percent(0.256, 1) is \"25.6%\"." }),
            fn("dateTime", ["seconds"], { parameterTypes: ["number"], returnType: "string?", example: "format.dateTime(timestamp)", summary: "A timestamp (seconds since 1970) as a relative medium date and a short time in the system locale and time zone, as legacy DateFormatter rows show it: \"Today at 3:00 PM\", \"Mar 5, 2027 at 9:30 AM\" in English. nil for a missing timestamp." }),
            fn("time", ["seconds"], { parameterTypes: ["number"], returnType: "string?", example: "format.time(timestamp)", summary: "A timestamp (seconds since 1970) as a short time in the system locale and time zone: \"3:00 PM\" in English. nil for a missing timestamp." }),
            fn("currency", ["amount", "currency", "trimZeros"], { parameterTypes: ["int", "string", "bool"], optional: 1, returnType: "string?", example: "format.currency(1999, \"USD\")", summary: "An amount in the currency's minor units (cents for USD) written with the currency's symbol, separators and number of digits: format.currency(1999, \"USD\") is \"$19.99\", format.currency(123456, \"EUR\") is \"1 234,56 €\", format.currency(1500, \"JPY\") is \"¥1,500\". trimZeros true drops trailing zero decimals and a separator left without digits, as an approximate figure reads: format.currency(1200, \"USD\", true) is \"$12\", format.currency(1230, \"USD\", true) is \"$12.3\". Unknown currencies are written as USD." }),
            fn("languageName", ["code", "locale"], { parameterTypes: ["string", "string"], optional: 1, returnType: "string?", example: "format.languageName(\"de\", \"en\") ?? code", summary: "The name of a language code in a locale's language, as the system writes it: format.languageName(\"de\", \"en\") is \"German\", format.languageName(\"de\", \"fr\") is \"allemand\". locale is a language or locale identifier, the system locale when omitted. nil when the system has no name for the code." }),
            fn("regionName", ["code", "locale"], { parameterTypes: ["string", "string"], optional: 1, returnType: "string?", example: "format.regionName(\"US\", \"en\")", summary: "The name of a region code (two letters or three digits, as written in a locale identifier) in a locale's language: format.regionName(\"US\", \"en\") is \"United States\". locale is the system locale when omitted. nil when the system has no name for the code." }),
            fn("scriptName", ["code", "locale"], { parameterTypes: ["string", "string"], optional: 1, returnType: "string?", example: "format.scriptName(\"Latn\", \"en\")", summary: "The name of a four-letter script code (title case, as written in a locale identifier) in a locale's language: format.scriptName(\"Cyrl\", \"en\") is \"Cyrillic\". locale is the system locale when omitted. nil when the system has no name for the code." }),
            fn("double", ["value"], { parameterTypes: ["number"], returnType: "string?", example: "format.double(0.1 * 3)", summary: "A number as Swift's String(describing: Double) writes it: the shortest text that reads back to the same double, \"3.0\" for a whole number, \"0.30000000000000004\" for 0.1 * 3, an exponent such as \"1e+16\" from 1e16 and \"5e-05\" below 1e-4. For matching legacy text built with \"\\(value)\". nil for a non-finite value." }),
        ]));
    }

    static get text() {
        return library('text', () => new LoomLibrary("text", "Reading text typed by the user and measuring shaped text. Pure and available to every document.", null, null, [
            fn("trimCharacters", ["text"], { parameterTypes: ["string"], returnType: "string?", example: "text.trimCharacters(field)", summary: "text without surrounding whitespace and newlines, trimmed the way legacy String.trimmed did: line separators U+2028 become newlines, leading whitespace scalars are dropped one at a time, and a trailing character (grapheme) that contains a whitespace or newline scalar is dropped from that scalar on, so \"x \\u{301}\" becomes \"x\" where trim keeps the combining mark. nil past 65,536 UTF-16 units." }),
            fn("find", ["text", "target"], { parameterTypes: ["string", "string"], returnType: "int?", example: "text.find(note, \"\\n\\n\\n\") != nil", summary: "The UTF-16 offset of the first occurrence of target in text as Foundation's range(of:) finds it without options (canonically equivalent characters match and a composed character sequence such as \\r\\n is never split), or nil. The search text.replacing uses can match where this one does not, so legacy loops that test range(of:) before replacing need both. nil for an empty target or past 65,536 UTF-16 units." }),
            fn("replacing", ["text", "target", "replacement"], { parameterTypes: ["string", "string", "string"], returnType: "string?", example: "text.replacing(note, \"\\n\\n\\n\", \"\\n\\n\")", summary: "text with every occurrence of target replaced as Foundation's replacingOccurrences(of:with:) does without options: matches compare canonically equivalent characters (a precomposed é matches e followed by U+0301) and never split a composed character sequence, unlike replace, which matches the exact scalars. text is returned unchanged for an empty target; nil past 65,536 UTF-16 units of input or output." }),
            fn("double", ["text"], { parameterTypes: ["string"], returnType: "double?", example: "text.double(field) ?? 0", summary: "The finite number text spells as Swift's Double(String) reads it, or nil: no whitespace is trimmed (\" 1\" is nil), \".5\", \"5.\", \"1e3\" and hexadecimal \"0x1p3\" parse, and \"inf\", \"nan\" or a value too large for a double are nil. For matching legacy input parsing exactly; parseDouble trims." }),
            fn("digits", ["text"], { parameterTypes: ["string"], returnType: "string", example: "text.digits(\"1,2a3\")", summary: "Only the digits 0-9 of text: text.digits(\"1,2a3\") is \"123\"." }),
            fn("number", ["text"], { parameterTypes: ["string"], returnType: "int?", example: "text.number(\"1,234\")", summary: "The integer written by text's digits, or nil when it has none: text.number(\"1,234\") is 1234." }),
            fn("withoutEmoji", ["text"], { parameterTypes: ["string"], returnType: "string", example: "text.withoutEmoji(title)", summary: "text without the characters that are only emoji, as legacy rank and title fields filter typed text: text.withoutEmoji(\"Bot 🤖\") is \"Bot \"." }),
            fn("glyphCount", ["text"], { parameterTypes: ["string"], returnType: "int?", example: "text.glyphCount(emoji) == 1", summary: "The number of glyphs CoreText draws for text as a plain attributed string (default font with system fallback), as CTLineGetGlyphCount: an emoji sequence the system font joins into one picture is 1, so text.glyphCount(emojiWithSkinTone(e, \"🏻\")) == 1 tells whether e takes a skin tone. nil past 4096 UTF-16 units." }),
            fn("rightToLeft", ["text"], { parameterTypes: ["string"], returnType: "bool", example: "text.rightToLeft(l10n(\"PeerInfo.ShowMoreText\")) ? 0 : 10", summary: "Whether CoreText lays text out right to left: its first glyph run (default font, natural direction) is right to left, as legacy code read CTRunGetStatus of a shaped line's first run to mirror an inset. False for empty text, text over 4096 UTF-16 units and text starting with a left-to-right or neutral-only run: text.rightToLeft(\"عرض المزيد\") is true, text.rightToLeft(\"Show more\") false." }),
            fn("drawingSize", ["text", "font"], { parameterTypes: ["string", "any"], optional: 1, returnType: "[number]", example: "text.drawingSize(title, 13)", summary: "Unconstrained native drawing bounds [width, height] for a plain string including trailing spaces, with the same font record as text.measure." }),
            fn("measure", ["text", "font", "maxWidth", "lineLimit"], { parameterTypes: ["any", "any", "number", "int"], optional: 3, returnType: "[number]", example: "text.measure(title, [\"size\": 13, \"weight\": \"medium\"], 300)", summary: "The size of text shaped by CoreText as [width, height, lineCount], equal to TextSystem.shapeAttributedText for the same string and font: lines wrap at maxWidth (default unlimited), the last of lineLimit lines is truncated with an ellipsis, width is the widest line rounded up and height is lines × (floor(ascent + descent) + 12 % spacing). font is a size or a record [\"size\": 13, \"weight\": \"medium\", \"design\": \"rounded\", \"monospaced\": false, \"digits\": false, \"features\": [\"cv09\"], \"name\": \"PostScript name\", \"kern\": 0.9] (system font unless name is set, default 13 regular; kern adds that many points after every character, like CoreText kerning). text may also be a list of spans [[\"text\": \"12\", \"weight\": \"semibold\", \"size\": 15], [\"text\": \".5\", \"size\": 12]] shaped as one paragraph, each span's size, weight, design, monospaced (mono), digits, features, name, kern or font record overriding font; line height then comes from the first span's font, as TextSystem.shapeAttributedText. Empty text is [0, 0, 0]. Works the same in the app, loom shot and test blocks. Font records also take style, the name of a host font style (as .font(\"style\") draws it: the theme's native font for that style, its style.weight variant when weight is given, the theme size otherwise), measured with the font the renderer uses and measured again when the theme's fonts change; markdown (\"medium\", \"bold\" or \"links\"), which measures the text as .markdown(mode) draws it, links as their text and **bold** in that weight; and truncation (\"middle\" or \"start\") for the last of lineLimit lines. In a view, a list of spans measured with a size or a font record without name is laid out by the renderer exactly as Text(spans:) with the matching font modifiers draws it (inline custom emoji, italic, quotes, spoilers; line height from the base font)." }),
            fn("size", ["text", "font", "maxWidth", "lineLimit"], { parameterTypes: ["any", "any", "number", "int"], optional: 3, returnType: "[number]", example: "text.size(\"End-to-end Encrypted\", 13)", summary: "text.measure without rounding the width: [width, height, lineCount] where width is the widest line's fractional typographic width, the width the native string size gives for the same string and font (kern included). For layouts that legacy code computed from the unrounded size, such as floor((size.width + 104) * 1.2)." }),
            fn("clusters", ["text", "font", "maxWidth", "lineLimit"], { parameterTypes: ["any", "any", "number", "int"], optional: 3, returnType: "[record]", example: "text.clusters(name, [\"size\": 15, \"weight\": \"semibold\"], 260, 1)", summary: "Every grapheme cluster of text shaped like text.measure, in visual order per line, as [\"text\", \"index\", \"length\", \"line\", \"x\", \"caret\", \"caretEnd\", \"width\", \"top\", \"baseline\", \"truncation\", \"font\", \"size\", \"glyphs\", \"glyphIndex\", \"lineAscent\", \"lineDescent\"]: x and width are the cluster's pen position and advance, caret the line's caret offset before the cluster (CTLineGetOffsetForStringIndex, which leaves out the kerning between the cluster and the one before it, as legacy code that placed each character at its caret offset did), caretEnd the caret offset after it (on a truncated line the offset where the hidden text starts, before the ellipsis kerning; x + width for the ellipsis), top and baseline its line's offsets from the top, font and size the run's font (a fallback or emoji font where CoreText chose one), glyphs how many glyphs it drew and glyphIndex the visual index of its first glyph on the line. A ligature is one cluster with all its characters; the ellipsis of a truncated last line is a cluster with truncation true. For animating each character on its own track." }),
            fn("frames", ["text", "font", "maxWidth", "lineLimit"], { parameterTypes: ["any", "any", "number", "int"], optional: 3, returnType: "[record]?", example: "text.frames(caption, 13, 320, 2)", summary: "Rounded width, baseline y and height of each line, including truncation on the last allowed line. Accepts strings or spans up to 16,384 UTF-16 units." }),
            fn("containerSize", ["text", "font", "maxWidth"], { parameterTypes: ["string", "any", "number"], optional: 2, returnType: "[number]?", example: "text.containerSize(title, 13)", summary: "The used width and height in a native text container including line padding. A positive maxWidth constrains the width. Returns nil over 16,384 UTF-16 units." }),
            fn("lines", ["text", "font", "maxWidth"], { parameterTypes: ["any", "any", "number"], optional: 2, returnType: "[record]?", example: "text.lines(caption, [\"size\": 15, \"weight\": \"medium\"], 320)", summary: "The lines text wraps into at maxWidth, each as [\"text\", \"index\", \"length\", \"width\", \"baseline\", \"ink\"]: text with its trailing space, index and length in UTF-16, width the typographic width without trailing spaces, baseline how far below the top of a one-line Text of that font the baseline sits, and ink the image bounds of what the line draws as [x, y, width, height] (x from the pen origin, y down from the baseline; emoji included), nil for a blank line. For centring and stacking lines by what they draw. text may be a list of spans, as in text.measure. nil for text over 16,384 UTF-16 units." }),
            fn("font", ["font"], { parameterTypes: ["any"], optional: 1, returnType: "record", example: "text.font([\"size\": 34, \"weight\": \"bold\", \"design\": \"rounded\"]).capHeight", summary: "The metrics of a font as NSFont reports them, in points and unrounded: [\"ascender\", \"descender\" (negative), \"leading\", \"capHeight\", \"xHeight\"]. font is the size or record text.measure takes." }),
            fn("ink", ["text", "font", "scale"], { parameterTypes: ["string", "any", "number"], optional: 2, returnType: "[number]?", example: "text.ink(\"$\", [\"size\": 22, \"weight\": \"bold\"])[0]", summary: "The bounds of the glyph outlines of one line of text as [x, y, width, height] in points, x from the pen origin and y down from the baseline (negative above it), as CTLineGetBoundsWithOptions with glyph path bounds. With scale, the device-pixel box a glyph mask of the text has at that backing scale: x from the middle of the advance, two pixels of margin on each side, snapped outwards. nil for text without ink, such as a space." }),
        ]));
    }

    static get time() {
        return library('time', () => new LoomLibrary("time", "A clock for live documents (countdowns, typewriters, tickers) and async delays. Public: tick and now are main-queue timers that fire at most every 33 ms, frame follows the display, and sleep suspends an action; all stop when the screen closes. A source restarts when one of its arguments changes value. Motion belongs in animation and keyframes; use these only for content that changes with time.", null, null, [
            fn("tick", ["intervalMs", "limit", "restart", "running"], { parameterTypes: ["number", "int", "any", "bool"], optional: 3, kind: LoomFunction.Kind.source, returnType: "int", example: "state t = 0 from time.tick(500)", summary: "Counts 0, 1, 2, … every intervalMs (at least 33): state t = 0 from time.tick(500). With limit > 0 it stops after reaching limit, so a finished sequence costs nothing: time.tick(28, 300). A new restart value starts again from 0 (time.tick(33, 125, run) with run += 1 in a Replay button); running false pauses it with no timer, true resumes from the current count." }),
            fn("now", ["intervalMs", "running"], { parameterTypes: ["number", "bool"], optional: 2, kind: LoomFunction.Kind.source, returnType: "double", example: "state now = 0 from time.now(1000)", summary: "The current time in seconds since 1970, updated every intervalMs (default 1000, at least 33) on multiples of the interval, so a clock flips on the second: state now = 0 from time.now(1000). running false stops it." }),
            fn("frame", ["maxFps", "restart", "running", "exact"], { parameterTypes: ["number", "any", "bool", "bool"], optional: 4, kind: LoomFunction.Kind.source, returnType: "number", example: "state ms = 0 from time.frame()", summary: "Milliseconds of visible time since it started, once per display frame: state ms = 0 from time.frame(). It runs only while the view is on screen (not hidden, occluded or minimised) and pauses otherwise; maxFps caps the rate (0 = the display's; untrusted documents at most 30). restart and running work as in tick. exact: true gives fractional milliseconds instead of whole ones, for motion computed in the document. Prefer keyframes and animation: they cost no main-thread time." }),
            fn("sleep", ["ms"], { parameterTypes: ["number"], kind: LoomFunction.Kind.async, returnType: "bool", example: "await time.sleep(500)", summary: "Suspends an action for ms milliseconds (clamped to 0…3600000) and resolves to true. Cancelled immediately when the screen closes or the await times out." }),
            fn("cancelAwaits", [], { kind: LoomFunction.Kind.action, example: "time.cancelAwaits()", summary: "Cancels all suspended actions in the current runtime." }),
            fn("media", [], { access: LoomAccess.app, returnType: "number", example: "state since = 0\non appear() { since = time.media() }", summary: "Monotonic time in seconds on the same clock as keyframes(since:)." }),
            fn("tzOffset", ["timestamp"], { parameterTypes: ["number"], optional: 1, returnType: "int", example: "time.tzOffset()", summary: "Local time zone offset from UTC in seconds at the given epoch timestamp (default now)." }),
            fn("dateParts", ["timestamp", "utc"], { parameterTypes: ["number", "bool"], optional: 1, returnType: "record?", example: "time.dateParts(now)", summary: "Calendar components { year, month, day, hour, minute, second, weekday, tzOffset } in local time or UTC." }),
            fn("dayStart", ["year", "month", "day"], { parameterTypes: ["int", "int", "int"], returnType: "int?", example: "time.dayStart(2026, 2, 1)", summary: "The Unix time at which a Gregorian calendar day starts in local time (the first valid instant when a time-zone change skips midnight), or nil for a day that does not exist, such as February 30." }),
        ]));
    }

    static get motion() {
        return library('motion', () => new LoomLibrary("motion", "The system's motion preferences (a source) and analytic spring curves for sampling keyframes (pure). Public.", null, null, [
            fn("springRemaining", ["t", "omega", "damping"], { parameterTypes: ["number", "number", "number"], returnType: "double", example: "motion.springRemaining(0.1, 21, 0.84)", summary: "The part of the way a spring released at rest still has to go after t seconds: 1 at t = 0, settling to 0. omega is the natural frequency (radians per second, sqrt(stiffness / mass)) and damping the damping ratio (below 1 it overshoots, 1 is critical). A value at time t is to + (from - to) * motion.springRemaining(t, omega, damping)." }),
            fn("springImpulse", ["t", "omega", "damping"], { parameterTypes: ["number", "number", "number"], returnType: "double", example: "1 - 0.14 * motion.springImpulse(t, 20, 0.45)", summary: "The displacement of an underdamped spring (damping below 1) struck at rest, scaled so its first peak is 1: 0 at t = 0, rising to 1 and ringing back to 0. A bounce of depth d is 1 - d * motion.springImpulse(t, omega, damping). 0 when damping is 1 or more." }),
            fn("springSettle", ["distance", "tolerance", "omega", "damping", "rate", "limit"], { parameterTypes: ["number", "number", "number", "number", "number", "number"], optional: 2, returnType: "double", example: "motion.springSettle(abs(to - from), 0.2, 21, 0.84, 120, 2)", summary: "Seconds until a spring over distance stays within tolerance of its target: scanning back from limit (default 2 s) in steps of 1 / rate (default 120), the first sample whose remaining distance exceeds tolerance, plus one step, at most limit. 0 when it never exceeds tolerance." }),
            fn("springSamples", ["from", "to", "omega", "damping", "count", "duration"], { parameterTypes: ["number", "number", "number", "number", "int", "number"], returnType: "[double]", example: "motion.springSamples(0, 1, 21, 1, 61, 0.5)", summary: "count values of a spring from from to to at evenly spaced times 0 … duration, the last exactly to (count 2…512): keyframes for a spring sampled on a fixed clock, .keyframes(x: motion.springSamples(0, 300, 21, 0.84, n, d), duration: d)." }),
            fn("ease", ["t", "curve"], { parameterTypes: ["number", "any"], returnType: "double", example: "motion.ease(0.5, \"easeInOut\")", summary: "The part of the way a timing curve has gone at t (0…1, clamped): a named curve (linear, easeIn, easeOut, easeInOut, default) or cubicBezier(x1, y1, x2, y2), as Core Animation plays it. Samples an eased track on the same clock as a spring: from + (to - from) * motion.ease(t / d, \"easeInOut\")." }),
            fn("reduced", [], { kind: LoomFunction.Kind.source, returnType: "bool", example: "state reduce = false from motion.reduced()", summary: "True while System Settings > Accessibility > Display > Reduce motion is on, updated when it changes: state reduce = false from motion.reduced(). Branch on it where legacy checks accessibilityDisplayShouldReduceMotion (a fade instead of a push or a spring)." }),
        ]));
    }

    static get p2d() {
        return library('p2d', () => new LoomLibrary("p2d", "Physics for views inside a Physics { } container (Loom2D). Actions, public. Element ids are the bodies' .id(...) values; velocities are in points per second. They do nothing when the host doesn't link Loom2D or no body has the id.", null, null, [
            fn("push", ["id", "dx", "dy"], { parameterTypes: ["string", "number", "number"], kind: LoomFunction.Kind.action, example: "p2d.push(\"card1\", 0, -900)", summary: "Adds (dx, dy) points per second to the body's velocity and wakes it: p2d.push(\"card1\", 0, -900)." }),
            fn("velocity", ["id", "vx", "vy"], { parameterTypes: ["string", "number", "number"], kind: LoomFunction.Kind.action, example: "p2d.velocity(\"ball\", 240, -320)", summary: "Sets the body's velocity in points per second." }),
            fn("glide", ["id", "x", "y", "seconds"], { parameterTypes: ["string", "number", "number", "number"], kind: LoomFunction.Kind.action, example: "p2d.glide(\"hero\", 180, 240, 0.4)", summary: "Drive a kinematic body to a point on the visible physics clock, then send on arrive(id). A glide replaces any previous glide on the same body." }),
            fn("spin", ["id", "degreesPerSecond"], { parameterTypes: ["string", "number"], kind: LoomFunction.Kind.action, example: "p2d.spin(\"wheel\", 180)", summary: "Adds angular velocity to the body." }),
            fn("place", ["id", "x", "y", "angle"], { parameterTypes: ["string", "number", "number", "number"], optional: 1, kind: LoomFunction.Kind.action, example: "p2d.place(\"ball\", 160, 80)", summary: "Moves the body's centre to (x, y) in the container (and its angle in degrees), keeping its velocity." }),
            fn("toss", ["id"], { parameterTypes: ["string"], kind: LoomFunction.Kind.action, example: "p2d.toss(\"card1\")", summary: "Throws the body up with a random sideways velocity and spin (deterministic per world)." }),
            fn("shake", ["strength"], { parameterTypes: ["number"], optional: 1, kind: LoomFunction.Kind.action, example: "p2d.shake(800)", summary: "Kicks every dynamic body with a random impulse (strength in points per second, default 600)." }),
            fn("gravity", ["x", "y"], { parameterTypes: ["number", "number"], kind: LoomFunction.Kind.action, example: "p2d.gravity(0, 1600)", summary: "Sets the world's gravity in points per second squared and wakes every body." }),
            fn("wake", [], { kind: LoomFunction.Kind.action, example: "p2d.wake()", summary: "Wakes every body." }),
            fn("reset", [], { kind: LoomFunction.Kind.action, example: "p2d.reset()", summary: "Puts every body back at its laid-out frame with no velocity." }),
            fn("burst", ["x", "y", "count", "power", "colors", "physics"], { parameterTypes: ["number", "number", "int", "number", "[string]", "string"], optional: 4, kind: LoomFunction.Kind.action, example: "p2d.burst(180, 240, 120)", summary: "Throws confetti up from (x, y) in the container: count pieces (default 80) at up to power points per second (default 900), in up to 8 colors (theme tokens or hex; default a bright confetti palette). Drawn by one instanced Metal layer over the container, gone when they land and fade. With several Physics containers, physics is the .id of the one to burst in (default the first on screen)." }),
            fn("confetti", ["count", "physics"], { parameterTypes: ["int", "string"], optional: 2, kind: LoomFunction.Kind.action, example: "p2d.confetti(150)", summary: "Rains confetti from the top edge of the container (count pieces, default 150). With several Physics containers, physics is the .id of the one to rain in (default the first on screen)." }),
            fn("steer", ["id", "x", "y", "speed", "acceleration"], { parameterTypes: ["string", "number", "any", "number", "number"], optional: 1, kind: LoomFunction.Kind.action, example: "p2d.steer(\"cow\", 240, 120, 60)", summary: "Walks a dynamic or kinematic body to (x, y) in the container on the physics clock: it accelerates at up to acceleration points per second squared (default 4 × speed) to at most speed points per second, slows down near the point, stops there and sends on arrive(id); it keeps colliding on the way. y nil steers only x (a side view with gravity). A new steer replaces the old one; speed 0 stops. A Sprite on the body plays its walk clip while it moves and idle when it stops, and faces the way it goes. The document does nothing per frame." }),
            fn("motor", ["id", "speed"], { parameterTypes: ["string", "number"], kind: LoomFunction.Kind.action, example: "p2d.motor(\"lift\", -80)", summary: "Sets the motor speed of the body's revolute, wheel (degrees per second) or prismatic (points per second) joints: p2d.motor(\"lift\", -80)." }),
            fn("position", ["id", "everyMs"], { parameterTypes: ["string", "number"], optional: 1, kind: LoomFunction.Kind.source, returnType: "[number]", example: "state ball = [0, 0] from p2d.position(\"ball\")", summary: "The body's centre [x, y] in container points, read back into state at most every everyMs (default 100, 0 = every frame) and once more when the world settles: state ball = [0, 0] from p2d.position(\"ball\"). Only a value that changed updates the slot." }),
            fn("angle", ["id", "everyMs"], { parameterTypes: ["string", "number"], optional: 1, kind: LoomFunction.Kind.source, returnType: "number", example: "state tilt = 0 from p2d.angle(\"plank\", 50)", summary: "The body's angle in degrees, read back like p2d.position: state tilt = 0 from p2d.angle(\"plank\", 50)." }),
            fn("positions", ["everyMs"], { parameterTypes: ["number"], optional: 1, kind: LoomFunction.Kind.source, returnType: "[string: [number]]", example: "state where = [:] from p2d.positions()", summary: "Every body with an .id as a record id: [x, y, angle], read back like p2d.position (default every 250 ms): state where = [:] from p2d.positions()." }),
            fn("regionQuery", ["x1", "y1", "x2", "y2"], { parameterTypes: ["number", "number", "number", "number"], returnType: "[string]", summary: "Returns up to 64 named bodies overlapping the axis-aligned rectangle in container points." }),
            fn("pointQuery", ["x", "y"], { parameterTypes: ["number", "number"], returnType: "string?", example: "let hit = p2d.pointQuery(x, y)", summary: "In an action: the id of the body under (x, y) in container points, or nil: let hit = p2d.pointQuery(x, y)." }),
            fn("raycast", ["x1", "y1", "x2", "y2", "layers"], { parameterTypes: ["number", "number", "number", "number", "any"], optional: 1, returnType: "record?", example: "let hit = p2d.raycast(x1, y1, x2, y2)", summary: "In an action: the first body hit by the segment from (x1, y1) to (x2, y2) in container points as [\"id\": id, \"x\": x, \"y\": y, \"nx\": nx, \"ny\": ny], or nil. layers (a list of Physics(layers:) names or a category bitmask) limits the hits to bodies in those layers." }),
            fn("shapeCast", ["radius", "x1", "y1", "x2", "y2", "layers"], { parameterTypes: ["number", "number", "number", "number", "number", "any"], optional: 1, returnType: "record?", example: "let hit = p2d.shapeCast(12, x1, y1, x2, y2)", summary: "In an action: sweeps a circle of radius points from (x1, y1) to (x2, y2) and returns the first rigid body it touches as [\"id\": id, \"x\": x, \"y\": y, \"fraction\": f] (the circle's centre at contact, f from 0 to 1 along the sweep), or nil. layers (a list of Physics(layers:) names or a category bitmask) limits the hits to bodies in those layers." }),
            fn("force", ["id", "fx", "fy", "x", "y"], { parameterTypes: ["string", "number", "number", "number", "number"], optional: 2, kind: LoomFunction.Kind.action, example: "p2d.force(\"kite\", 0, -900)", summary: "Applies a force (kg·points/s²) for the next physics step at the body's centre or at the container point (x, y). Call it from on fixedTick." }),
            fn("torque", ["id", "torque"], { parameterTypes: ["string", "number"], kind: LoomFunction.Kind.action, example: "p2d.torque(\"wheel\", 5000)", summary: "Applies a torque (kg·points²/s²) for the next physics step." }),
            fn("boxCast", ["width", "height", "x1", "y1", "x2", "y2", "layers", "ignore", "oneWay"], { parameterTypes: ["number", "number", "number", "number", "number", "number", "any", "string", "bool"], optional: 3, returnType: "record?", example: "let hit = p2d.boxCast(20, 30, x, y, x + dx, y + dy, [\"ground\"], \"hero\")", summary: "In an action: sweeps an axis-aligned box width × height points with its centre from (x1, y1) to (x2, y2) and returns the first solid shape it touches as [\"id\":, \"x\":, \"y\": (the box centre at contact), \"fraction\": 0…1 along the sweep, \"nx\":, \"ny\": (the contact normal out of the obstacle), \"vx\":, \"vy\": (the obstacle's velocity, for moving platforms), \"oneWay\":], or nil. layers limits the obstacles, ignore skips one body (the mover itself), and oneWay: true also stops on one-way platforms when the box moves down onto them. The building block for kinematic character controllers written in Loom." }),
            fn("keys", [], { returnType: "[string]", example: "let held = p2d.keys()", summary: "In an action: the names of the keys held down now, sorted (\"left\", \"right\", \"up\", \"down\", \"space\", letters), for polling input in on fixedTick. A click in the container focuses it for keys." }),
            fn("body", ["id"], { parameterTypes: ["string"], returnType: "record?", example: "let hero = p2d.body(\"hero\")", summary: "In an action: the body's state at the last step as [\"x\": x, \"y\": y, \"angle\": degrees, \"vx\": vx, \"vy\": vy] (centre in container points, velocity in points per second), or nil: let hero = p2d.body(\"hero\")." }),
            fn("input", ["id", "move", "jump", "down"], { parameterTypes: ["string", "number", "bool", "bool"], optional: 2, kind: LoomFunction.Kind.action, example: "p2d.input(\"hero\", 1, true)", summary: "Holds the input of a .body(.platformer) character until the next call: move -1…1, jump held (a press is buffered, a release cuts the jump short), down held (down with a jump drops through a one-way platform). It adds to the arrow keys when the character has keys: true." }),
            fn("controller", ["id"], { parameterTypes: ["string"], returnType: "record?", example: "let hero = p2d.controller(\"hero\")", summary: "In an action: a .body(.platformer) character as [\"x\", \"y\", \"vx\", \"vy\", \"grounded\", \"state\", \"facing\", \"wall\", \"coyote\"] (centre and velocity in container points; state is \"idle\", \"run\", \"jump\" or \"fall\"), or nil." }),
            fn("play", ["id", "clip", "restart"], { parameterTypes: ["string", "string", "bool"], optional: 1, kind: LoomFunction.Kind.action, example: "p2d.play(\"hero\", \"attack\", true)", summary: "Switches a Sprite to a clip of its sprite sheet (restart: true replays it from the first frame). The Sprite's clip: argument takes over again when its value changes." }),
            fn("cameraShake", ["amount"], { parameterTypes: ["number"], optional: 1, kind: LoomFunction.Kind.action, example: "p2d.cameraShake(0.6)", summary: "Adds trauma 0…1 (default 0.5) to the Physics(camera:) shake; the offset grows with trauma squared and decays at the camera's shakeDecay per second." }),
            fn("camera", [], { returnType: "record?", example: "let view = p2d.camera()", summary: "In an action: the visible world rectangle of a Physics(camera:) container as [\"x\", \"y\", \"w\", \"h\"] in container points, or nil without a camera." }),
            fn("time", [], { returnType: "double", example: "let t = p2d.time()", summary: "In an action: the fixed-step game time in seconds (physics steps × step length, scaled by timeScale and stopped while paused)." }),
            fn("path", ["x1", "y1", "x2", "y2", "diagonal"], { parameterTypes: ["number", "number", "number", "number", "bool"], optional: 1, returnType: "[[number]]?", example: "let route = p2d.path(hx, hy, x, y)", summary: "In an action: an A* path over the collision grid of the container's Tilemaps from (x1, y1) to (x2, y2) in container points, as a list of [x, y] tile centres (straightened where the line is clear), or nil when no path exists. diagonal (default true) allows corner-safe diagonal steps." }),
            fn("tile", ["x", "y", "layer"], { parameterTypes: ["number", "number", "string"], optional: 1, returnType: "int", example: "let gid = p2d.tile(x, y, \"ground\")", summary: "In an action: the tile id at a container point (the first colliding layer, or the named layer), 0 for empty." }),
            fn("setTile", ["x", "y", "id", "layer"], { parameterTypes: ["number", "number", "int", "string"], optional: 1, kind: LoomFunction.Kind.action, example: "p2d.setTile(x, y, 0, \"ground\")", summary: "Changes the tile at a container point (0 clears it). The tile's chunk is redrawn and its colliders are merged again on the next step." }),
            fn("objects", ["type"], { parameterTypes: ["string"], optional: 1, returnType: "[record]", example: "let spawns = p2d.objects(\"spawn\")", summary: "In an action: the object layer entries of the container's Tilemaps (Tiled points and rectangles) as [\"id\", \"name\", \"type\", \"x\", \"y\", \"w\", \"h\", \"props\"] in container points, optionally only those of a type." }),
            fn("jump", ["id", "power", "spin"], { parameterTypes: ["string", "number", "number"], optional: 2, kind: LoomFunction.Kind.action, example: "p2d.jump(\"msg\")", summary: "Throws the body up with a random sideways velocity and spin; on a Text with .letters every letter jumps on its own spring and settles back into the static text: .onHover { if hovering { p2d.jump(\"msg\") } }. power in points per second (default 520), spin in degrees per second (default 540)." }),
        ]));
    }

    static get g3d() {
        return library('g3d', () => new LoomLibrary("g3d", "Queries and physics actions for a Metal Scene3D(camera:) (Loom3D), public. Ids are the nodes' .id(...) values, positions are in world units. They read the scene of the view whose handler runs and return nil when the host doesn't link Loom3D or nothing matches.", null, null, [
            fn("height", ["x", "z", "id"], { parameterTypes: ["number", "number", "string"], optional: 1, returnType: "number?", example: "let y = g3d.height(4, 2, \"ground\")", summary: "Reads the visible surface height at world x and z. Omit id to use the first terrain. Returns nil outside the grid." }),
            fn("normal", ["x", "z", "id"], { parameterTypes: ["number", "number", "string"], optional: 1, returnType: "[number]?", example: "let slope = g3d.normal(4, 2)", summary: "Reads the world-space unit face normal at the terrain surface or nil outside the grid. Omit id to use the first terrain." }),
            fn("sculpt", ["id", "x", "z", "radius", "amount"], { parameterTypes: ["string", "number", "number", "number", "number"], kind: LoomFunction.Kind.action, example: "g3d.sculpt(\"ground\", 4, 2, 3, 0.5)", summary: "Raises or lowers terrain with a smooth radial falloff, updates affected chunks and wakes bodies. Changing the terrain arguments resets edits." }),
            fn("position", ["id"], { parameterTypes: ["string"], returnType: "[number]?", example: "let p = g3d.position(\"hero\")", summary: "In an action: the node's world position [x, y, z] at this frame (moving nodes included), or nil: let p = g3d.position(\"hero\")." }),
            fn("hit", ["id", "tag", "margin"], { parameterTypes: ["string", "string", "number"], optional: 1, returnType: "string?", example: "let hit = g3d.hit(\"hero\", \"car\", 0.1)", summary: "In an action: the id of the first node with .tag(tag) whose world box overlaps the box of node id (both shrunk by margin world units in x and z), or nil: if g3d.hit(\"hero\", \"car\", 0.1) != nil { dead = true }." }),
            fn("pick", ["x", "y", "point"], { parameterTypes: ["number", "number", "bool"], optional: 1, returnType: "any", example: "let hit = g3d.pick(x, y, true)", summary: "Returns the nearest node id under a scene point, or nil. Pass true for a record containing id and world x, y, z. Terrain hits follow the triangles and step walls." }),
            fn("velocity", ["id"], { parameterTypes: ["string"], returnType: "[number]?", example: "let v = g3d.velocity(\"ball\")", summary: "In an action: the linear velocity [vx, vy, vz] of the node's .body3d in world units per second, or nil." }),
            fn("pointQuery", ["x", "y", "z"], { parameterTypes: ["number", "number", "number"], returnType: "string?", summary: "Returns a named physics body containing the world point, or nil." }),
            fn("regionQuery", ["x1", "y1", "z1", "x2", "y2", "z2"], { parameterTypes: ["number", "number", "number", "number", "number", "number"], returnType: "[string]", summary: "Returns up to 64 named physics bodies overlapping the axis-aligned world box." }),
            fn("raycast", ["x1", "y1", "z1", "x2", "y2", "z2", "layers"], { parameterTypes: ["number", "number", "number", "number", "number", "number", "any"], optional: 1, returnType: "record?", example: "let hit = g3d.raycast(0, 2, 0, 0, -2, 0)", summary: "In an action: the first .body3d shape hit by the segment from (x1, y1, z1) to (x2, y2, z2) as [\"id\": id, \"x\": x, \"y\": y, \"z\": z, \"nx\": nx, \"ny\": ny, \"nz\": nz], or nil. layers (a list of Scene3D(layers:) names or a category bitmask) limits the hits to bodies in those layers." }),
            fn("shapeCast", ["radius", "x1", "y1", "z1", "x2", "y2", "z2", "layers"], { parameterTypes: ["number", "number", "number", "number", "number", "number", "number", "any"], optional: 1, returnType: "record?", example: "let hit = g3d.shapeCast(0.3, 0, 2, 0, 0, -2, 0)", summary: "In an action: sweeps a sphere of radius world units from (x1, y1, z1) to (x2, y2, z2) and returns the first rigid body as [\"id\":, \"x\":, \"y\":, \"z\":, \"nx\":, \"ny\":, \"nz\":, \"fraction\":] (the sphere centre at contact), or nil. layers (a list of Scene3D(layers:) names or a category bitmask) limits the hits to bodies in those layers." }),
            fn("push", ["id", "dx", "dy", "dz"], { parameterTypes: ["string", "number", "number", "number"], kind: LoomFunction.Kind.action, example: "g3d.push(\"ball\", 0, 6, 0)", summary: "Adds (dx, dy, dz) world units per second to the body's velocity and wakes it: g3d.push(\"ball\", 0, 6, 0)." }),
            fn("impulse", ["id", "x", "y", "z"], { parameterTypes: ["string", "number", "number", "number"], kind: LoomFunction.Kind.action, example: "g3d.impulse(\"crate\", 2, 0, 0)", summary: "Applies a linear impulse (kg·units/s) at the body's centre of mass, so heavier bodies move less." }),
            fn("setVelocity", ["id", "vx", "vy", "vz"], { parameterTypes: ["string", "number", "number", "number"], kind: LoomFunction.Kind.action, example: "g3d.setVelocity(\"ball\", 0, 0, -4)", summary: "Sets the body's linear velocity in world units per second." }),
            fn("spin", ["id", "x", "y", "z"], { parameterTypes: ["string", "number", "number", "number"], kind: LoomFunction.Kind.action, example: "g3d.spin(\"top\", 0, 360, 0)", summary: "Adds angular velocity in degrees per second about the world axes." }),
            fn("place", ["id", "x", "y", "z"], { parameterTypes: ["string", "number", "number", "number"], kind: LoomFunction.Kind.action, example: "g3d.place(\"ball\", 0, 2, 0)", summary: "Moves the body to (x, y, z), keeping its rotation, with no velocity." }),
            fn("gravity", ["x", "y", "z"], { parameterTypes: ["number", "number", "number"], kind: LoomFunction.Kind.action, example: "g3d.gravity(0, -9.81, 0)", summary: "Sets the scene's gravity in world units per second squared and wakes every body." }),
            fn("drive", ["id", "throttle", "steer", "brake"], { parameterTypes: ["string", "number", "number", "number"], optional: 2, kind: LoomFunction.Kind.action, example: "g3d.drive(\"car\", 1, -0.5)", summary: "Drives a .body3d(.vehicle): throttle -1…1 (reverse to full), steer -1…1 (left to right of the steer: angle), brake 0…1; it holds until the next drive." }),
            fn("vehicle", ["id"], { parameterTypes: ["string"], returnType: "record?", example: "let car = g3d.vehicle(\"car\")", summary: "In an action: [\"speed\": forward speed, \"wheels\": n, \"contacts\": wheels on the ground, \"steer\": degrees] for a vehicle, or nil." }),
            fn("walk", ["id", "vx", "vz"], { parameterTypes: ["string", "number", "number"], kind: LoomFunction.Kind.action, example: "g3d.walk(\"hero\", 3, 0)", summary: "Sets the horizontal walking velocity of a .body3d(.character) in units per second; it keeps walking until the next walk: g3d.walk(\"hero\", 3, 0)." }),
            fn("jump", ["id", "speed"], { parameterTypes: ["string", "number"], optional: 1, kind: LoomFunction.Kind.action, example: "g3d.jump(\"hero\")", summary: "Makes a grounded .body3d(.character) jump with its jump: speed (or speed) in units per second; ignored in the air." }),
            fn("grounded", ["id"], { parameterTypes: ["string"], returnType: "bool?", example: "if g3d.grounded(\"hero\") == true { … }", summary: "In an action: whether the character stands on walkable ground, or nil for a node that is not a character." }),
            fn("keys", [], { returnType: "[string]", example: "let held = g3d.keys()", summary: "In an action: the names of the keys held down now, sorted (\"left\", \"right\", \"up\", \"down\", \"space\", letters), for polling input in on fixedTick. A click in the scene focuses it for keys." }),
            fn("body", ["id"], { parameterTypes: ["string"], returnType: "record?", example: "let b = g3d.body(\"bird\")", summary: "In an action: the body's state on the current physics step as [\"position\":, \"center\":, \"rotation\": [x, y, z, w], \"velocity\":, \"spin\": rad/s, \"forward\": -z, \"up\": +y, \"right\": +x, \"mass\":, \"awake\":] (vectors are [x, y, z] lists in world space), or nil." }),
            fn("contacts", ["id"], { parameterTypes: ["string"], returnType: "list", example: "for c in g3d.contacts(\"bird\") { … }", summary: "In an action: the shapes touching the body now (contact stay), up to 16, as [\"id\":, \"normal\": [x, y, z] pointing into the body, \"point\":, \"impulse\":]." }),
            fn("overlap", ["center", "radius", "layers"], { parameterTypes: ["any", "number", "any"], optional: 1, returnType: "list", example: "g3d.overlap([0, 1, 0], 2, [\"ground\"])", summary: "In an action: ids of bodies within radius of the [x, y, z] centre (up to 64, sorted); layers limits them." }),
            fn("tickBudget", [], { returnType: "record", example: "g3d.tickBudget().frozen", summary: "In an action: [\"budgetMs\":, \"lastMs\":, \"maxMs\":, \"frozen\":, \"diagnostic\":] for the document's on fixedTick; it freezes after repeated overruns." }),
            fn("setCamera", ["eye", "target", "up", "fov"], { parameterTypes: ["any", "any", "any", "number"], optional: 4, kind: LoomFunction.Kind.action, example: "g3d.setCamera([0, 5, 10], [0, 0, 0], [0, 1, 0])", summary: "Places the camera at eye [x, y, z] looking at target with the up vector (roll) and fov in degrees, overriding Scene3D(camera:) until g3d.setCamera() with no arguments. Call it from on tick for smooth motion; camera behaviours (chase, orbit) are written in Loom, see loom:chase." }),
            fn("force", ["id", "force", "at"], { parameterTypes: ["string", "any", "any"], optional: 1, kind: LoomFunction.Kind.action, example: "g3d.force(\"bird\", [0, 9.81, 0])", summary: "Applies a world-space force [x, y, z] in newtons for the current physics step, at the body's centre of mass or at the world point at:. Call it from on fixedTick." }),
            fn("torque", ["id", "torque"], { parameterTypes: ["string", "any"], kind: LoomFunction.Kind.action, example: "g3d.torque(\"bird\", [0, 1, 0])", summary: "Applies a world-space torque [x, y, z] in newton-metres for the current physics step." }),
            fn("applyImpulse", ["id", "impulse", "at"], { parameterTypes: ["string", "any", "any"], optional: 1, kind: LoomFunction.Kind.action, example: "g3d.applyImpulse(\"bird\", [0, 2, 0])", summary: "Applies a world-space linear impulse [x, y, z] at the centre of mass or the world point at:." }),
            fn("angularImpulse", ["id", "impulse"], { parameterTypes: ["string", "any"], kind: LoomFunction.Kind.action, example: "g3d.angularImpulse(\"top\", [0, 1, 0])", summary: "Applies a world-space angular impulse [x, y, z]." }),
            fn("setSpin", ["id", "spin"], { parameterTypes: ["string", "any"], kind: LoomFunction.Kind.action, example: "g3d.setSpin(\"bird\", [0, 0, 0])", summary: "Sets the body's angular velocity [x, y, z] in radians per second." }),
            fn("orient", ["id", "rotation"], { parameterTypes: ["string", "any"], kind: LoomFunction.Kind.action, example: "g3d.orient(\"bird\", [0, 0, 0, 1])", summary: "Sets the body's rotation to the quaternion [x, y, z, w], keeping its position." }),
            fn("motor", ["id", "speed"], { parameterTypes: ["string", "number"], kind: LoomFunction.Kind.action, example: "g3d.motor(\"hinge\", 90)", summary: "Sets the motor speed of the body's .joint3d hinges (degrees per second) and sliders (units per second)." }),
            fn("wake", [], { kind: LoomFunction.Kind.action, example: "g3d.wake()", summary: "Wakes every body." }),
            fn("reset", [], { kind: LoomFunction.Kind.action, example: "g3d.reset()", summary: "Puts every body back where the document places it, with no velocity." }),
            fn("cameraShake", ["amount"], { parameterTypes: ["number"], optional: 1, kind: LoomFunction.Kind.action, example: "g3d.cameraShake(0.6)", summary: "Adds trauma 0…1 (default 0.5) to the follow camera's shake (amplitude shake: world units, decaying at shakeDecay per second)." }),
            fn("navPath", ["x1", "y1", "z1", "x2", "y2", "z2"], { parameterTypes: ["number", "number", "number", "number", "number", "number"], returnType: "[[number]]?", example: "let route = g3d.navPath(0, 0, 0, 6, 1, -4)", summary: "In an action: the shortest path over the scene's navmesh (the top faces of nodes with .navmesh()) as a list of [x, y, z] corners, from and to the nearest points on the mesh, or nil when they aren't connected." }),
            fn("navNearest", ["x", "y", "z"], { parameterTypes: ["number", "number", "number"], returnType: "[number]?", example: "let p = g3d.navNearest(x, 0, z)", summary: "In an action: the nearest point [x, y, z] on the scene's navmesh, or nil without one." }),
            fn("navigate", ["id", "x", "y", "z", "speed"], { parameterTypes: ["string", "number", "number", "number", "number"], optional: 1, kind: LoomFunction.Kind.action, example: "g3d.navigate(\"hero\", 4, 0, -3, 3)", summary: "Walks a .body3d(.character) along the navmesh path to the point at speed units per second (default 3), steering with g3d.walk on every physics step; on arrive3d(id) runs when it gets there. g3d.walk cancels it." }),
            fn("path", ["grid", "from", "to", "radius"], { parameterTypes: ["string", "[number]", "[number]", "number"], optional: 1, returnType: "[[number]]?", example: "let route = g3d.path(\"farm\", [x, z], [tx, tz], 0.3)", summary: "In an action: a walking route over the NavGrid with that .id from [x, z] to [x, z] for an agent of radius world units (default 0, at most 4 cells), as smoothed [x, z] waypoints starting at from. It keeps radius away from blocked: shapes; when the target is blocked or cut off it ends at the nearest point it can reach. nil when nothing near from is free or the scene's path budget is spent." }),
            fn("reachable", ["grid", "from", "to", "radius"], { parameterTypes: ["string", "[number]", "[number]", "number"], optional: 1, returnType: "bool?", example: "let ok = g3d.reachable(\"farm\", [hx, hz], [x, z], 0.3)", summary: "In an action: whether an agent of radius can walk on the NavGrid from [x, z] to a free [x, z]; nil when the grid is missing or the scene's path budget is spent." }),
            fn("nearestFree", ["grid", "point", "radius"], { parameterTypes: ["string", "[number]", "number"], optional: 1, returnType: "[number]?", example: "let spot = g3d.nearestFree(\"farm\", [x, z], 0.3)", summary: "In an action: the point [x, z] itself when an agent of radius fits there on the NavGrid, otherwise the centre of the nearest cell where it fits, or nil." }),
            fn("time", [], { returnType: "double", example: "let t = g3d.time()", summary: "In an action: the scene clock in seconds, rounded to 0.1 ms. It advances only while the scene runs, so it stops while the scene is paused, over its frame budget or hidden; it is not wall time." }),
            fn("fixedTime", [], { returnType: "double", example: "let t = g3d.fixedTime()", summary: "In an action: the fixed-step physics time in seconds (scaled by timeScale, stopped while paused)." }),
            fn("play", ["id", "clip", "loop", "blend", "speed"], { parameterTypes: ["string", "string", "bool", "number", "number"], optional: 3, kind: LoomFunction.Kind.action, example: "g3d.play(\"hero\", \"run\", true, 0.2)", summary: "Starts playing an animation clip on a Model node, optionally looping, cross-fading over blend seconds, and setting speed." }),
            fn("stop", ["id"], { parameterTypes: ["string"], kind: LoomFunction.Kind.action, example: "g3d.stop(\"hero\")", summary: "Stops skeletal animation playback on a Model node." }),
            fn("setSpeed", ["id", "speed"], { parameterTypes: ["string", "number"], kind: LoomFunction.Kind.action, example: "g3d.setSpeed(\"hero\", 1.5)", summary: "Sets playback speed multiplier on a Model node." }),
            fn("setTime", ["id", "seconds"], { parameterTypes: ["string", "number"], kind: LoomFunction.Kind.action, example: "g3d.setTime(\"hero\", 0.4)", summary: "Seeks the active animation clip on a Model node to a time in seconds." }),
            fn("jointPosition", ["id", "joint"], { parameterTypes: ["string", "string"], returnType: "[number]?", example: "let hand = g3d.jointPosition(\"hero\", \"rightHand\")", summary: "In an action: returns the world position [x, y, z] of a joint on a Model node, or nil." }),
            fn("clips", ["id"], { parameterTypes: ["string"], returnType: "[string]", example: "let list = g3d.clips(\"hero\")", summary: "In an action: returns the animation clip names available on a Model node." }),
            fn("joints", ["id"], { parameterTypes: ["string"], returnType: "[string]", example: "let names = g3d.joints(\"hero\")", summary: "In an action: returns the joint names of a Model node's skeleton." }),
        ]));
    }

    static get audio() {
        return library('audio', () => new LoomLibrary("audio", "Game sound (LoomAudio): one-shot effects, loops, music with crossfades, volumes and 2D/3D positional sound, public. Names are sounds of the plugin package's assets/ (\"jump.wav\" or \"jump\"), sounds the host registered, or built-in ones (\"builtin:coin\"). Keys name loops started with audio.start; ids are elements' .id(...) values. They do nothing when the host doesn't link LoomAudio.", null, null, [
            fn("play", ["name", "volume", "pan", "pitch"], { parameterTypes: ["string", "number", "number", "number"], optional: 3, kind: LoomFunction.Kind.action, permission: "audio", example: "audio.play(\"builtin:coin\")", summary: "Plays a sound once: volume 0…1 (default 1), pan -1 (left)…1 (right), pitch 0.25…4 (playback rate, default 1). A sound already playing as many times as its voice limit stops its oldest copy." }),
            fn("playAt", ["name", "position", "volume", "pitch"], { parameterTypes: ["string", "[number]", "number", "number"], optional: 2, kind: LoomFunction.Kind.action, permission: "audio", example: "audio.playAt(\"builtin:hit\", [x, y])", summary: "Plays a sound once at a point: [x, y] in points of the view for 2D (panned and attenuated from the listener), [x, y, z] in world units in a Scene3D." }),
            fn("playOn", ["id", "name", "volume", "pitch"], { parameterTypes: ["string", "string", "number", "number"], optional: 2, kind: LoomFunction.Kind.action, permission: "audio", example: "audio.playOn(\"hero\", \"builtin:jump\")", summary: "Plays a sound once at the element or 3D node with that id, following it while it plays." }),
            fn("start", ["key", "name", "volume", "pitch", "id"], { parameterTypes: ["string", "string", "number", "number", "string"], optional: 3, kind: LoomFunction.Kind.action, permission: "audio", example: "audio.start(\"engine\", \"builtin:engine\", 0.6)", summary: "Starts a looping sound under key (replacing a loop with the same key); with id it follows that element or 3D node." }),
            fn("stop", ["key", "fade"], { parameterTypes: ["string", "number"], optional: 1, kind: LoomFunction.Kind.action, permission: "audio", example: "audio.stop(\"engine\")", summary: "Stops the loop with that key, or every voice of the sound with that name, fading out over fade seconds (default 0.05)." }),
            fn("set", ["key", "volume", "pitch"], { parameterTypes: ["string", "number", "number"], optional: 1, kind: LoomFunction.Kind.action, permission: "audio", example: "audio.set(\"engine\", 0.8, 1 + speed / 20)", summary: "Changes the volume and pitch of the loop with that key." }),
            fn("music", ["name", "fade", "volume", "loop"], { parameterTypes: ["string", "number", "number", "bool"], optional: 3, kind: LoomFunction.Kind.action, permission: "audio", example: "audio.music(\"builtin:music2\", 1.5)", summary: "Plays music, crossfading from the current track over fade seconds (default 1). Loops unless loop is false. The same track keeps playing." }),
            fn("stopMusic", ["fade"], { parameterTypes: ["number"], optional: 1, kind: LoomFunction.Kind.action, permission: "audio", example: "audio.stopMusic(2)", summary: "Fades the music out over fade seconds (default 1)." }),
            fn("volume", ["bus", "value"], { parameterTypes: ["string", "number"], kind: LoomFunction.Kind.action, permission: "audio", example: "audio.volume(\"music\", 0.4)", summary: "Sets the volume 0…1 of the \"master\", \"music\" or \"effects\" bus of this view." }),
            fn("pause", [], { kind: LoomFunction.Kind.action, permission: "audio", example: "audio.pause()", summary: "Pauses every sound and the music of this view where they are." }),
            fn("resume", [], { kind: LoomFunction.Kind.action, permission: "audio", example: "audio.resume()", summary: "Resumes what audio.pause() paused." }),
            fn("stopAll", [], { kind: LoomFunction.Kind.action, permission: "audio", example: "audio.stopAll()", summary: "Stops every sound of this view (not the music)." }),
            fn("preload", ["names"], { parameterTypes: ["[string]"], kind: LoomFunction.Kind.action, permission: "audio", example: "audio.preload([\"jump\", \"coin\"])", summary: "Decodes and prepares sounds now so their first play starts without delay." }),
            fn("duration", ["name"], { parameterTypes: ["string"], returnType: "double?", permission: "audio", example: "let d = audio.duration(\"jump\")", summary: "In an action: the sound's length in seconds, or nil when it isn't available." }),
            fn("playing", ["key"], { parameterTypes: ["string"], returnType: "bool", permission: "audio", example: "if !audio.playing(\"engine\") { … }", summary: "In an action: whether the loop with that key, or any voice of the sound with that name, is playing." }),
            fn("voices", [], { returnType: "int", permission: "audio", example: "let n = audio.voices()", summary: "In an action: the number of voices this view is playing." }),
        ]));
    }

    static get scroll() {
        return library('scroll', () => new LoomLibrary("scroll", "Scrolling a ScrollView from an action, public: to an edge, to an element or to an offset. The scroll happens after the action's changes are laid out, so a row the action appends can be the target. Ids are .id(...) values; a row of a lazy list that is not realised yet is realised first. Read the offset with ScrollView(offset: $y) and the extents with .geometry($g).", null, null, [
            fn("to", ["id", "anchor", "animated", "offset"], { parameterTypes: ["string", "string", "bool", "number"], optional: 3, kind: LoomFunction.Kind.action, example: "scroll.to(\"chat\", \"bottom\")", summary: "When id names a ScrollView: scrolls it to an edge, anchor \"top\" (the default) or \"bottom\" (\"leading\" or \"trailing\" for a horizontal one); \"bottom\" also pins a ScrollView(anchor: .bottom) list to the bottom again. When id names a view inside a ScrollView: scrolls the nearest one so the view is shown, anchor \"nearest\" (the default: only as far as needed), \"top\", \"center\" or \"bottom\", then offset points further (default 0) along the scroll axis, clamped to the content. animated defaults to true. Does nothing when no view has the id." }),
            fn("by", ["id", "delta", "animated"], { parameterTypes: ["string", "number", "bool"], optional: 1, kind: LoomFunction.Kind.action, example: "scroll.by(\"article\", -50)", summary: "Scrolls the ScrollView with that id by delta points from its current offset (negative scrolls up or toward the leading edge), clamped to its content. animated defaults to true." }),
            fn("toOffset", ["id", "offset", "animated"], { parameterTypes: ["string", "number", "bool"], optional: 1, kind: LoomFunction.Kind.action, example: "scroll.toOffset(\"feed\", 0, false)", summary: "Scrolls the ScrollView with that id to offset points from its top (from its leading edge when horizontal), clamped to its content. animated defaults to true." }),
            fn("reveal", ["id", "gap", "animated"], { parameterTypes: ["string", "number", "bool"], optional: 2, kind: LoomFunction.Kind.action, example: "scroll.reveal(\"row-42\", 16, false)", summary: "Scrolls the vertical ScrollView around the view with that id so that the view starts gap points (default 0) under its top content inset. Does nothing while all of the view shows between the content insets, or when no view has the id. animated defaults to true." }),
        ]));
    }

    static get haptic() {
        return library('haptic', () => new LoomLibrary("haptic", "Force Touch trackpad feedback (NSHapticFeedbackManager), public, no grant. A tap is felt only while a finger rests on a Force Touch trackpad; elsewhere (a mouse, a Mac without one) it does nothing. Nothing plays while the view is hidden, occluded or minimised or the app is in the background. Untrusted and user documents (add-ons) feel it only as the result of a user action: within 2 s of a click, key or command the view handled, at most 4 calls per action and 8 taps a second; app documents have no action rule and 30 taps a second.", null, null, [
            fn("tap", ["kind", "timing"], { parameterTypes: ["string", "string"], optional: 2, kind: LoomFunction.Kind.action, example: "haptic.tap(\"levelChange\")", summary: "Plays one tap: kind \"generic\" (the default), \"alignment\" (a snap into place) or \"levelChange\" (a step to a new level, the strongest). timing \"now\" (the default) or \"drawCompleted\", which waits for the window's next display pass so the tap lands with the frame that shows the change." }),
            fn("pattern", ["steps"], { parameterTypes: ["[any]"], kind: LoomFunction.Kind.action, example: "haptic.pattern([\"generic\", 60, \"generic\", 120, \"levelChange\"])", summary: "Plays a short rhythm: each string is a tap of that kind, each number a pause in milliseconds before the next tap (taps are at least 20 ms apart). At most 8 taps within 1 s for untrusted and user documents (16 within 2 s for app documents); later steps are dropped. A new pattern replaces the one still playing, and a tap is skipped when the view is hidden by then." }),
        ]));
    }

    static get effects() {
        return library('effects', () => new LoomLibrary("effects", "One-shot overlay effects drawn above the document and its native views, public: an animation played once at an element, and a parabolic flight of a picture from one place to an element. Names go to the host's overlay effect factory (LoomView.overlayEffects); without a factory, or for a name it doesn't know, nothing is drawn and the completion event still arrives. Overlays never take clicks.", null, null, [
            fn("play", ["name", "at", "options"], { parameterTypes: ["string", "string", "record"], optional: 1, kind: LoomFunction.Kind.action, example: "effects.play(\"effect:7\", \"row-7\", [\"size\": 80, \"anchor\": \"trailing\", \"inset\": 14])", summary: "Plays the effect once above the element with id at: its centre sits at anchor (\"center\" or an edge such as \"trailing\"), inset points in from that edge, at size (a number or [w, h]; default the element's size), and removes it when the host reports it finished or after duration seconds (default 3). then names an on handler called when it is removed." }),
            fn("fly", ["name", "from", "to", "options"], { parameterTypes: ["any", "any", "string", "record"], optional: 1, kind: LoomFunction.Kind.action, example: "effects.fly(\"sticker:7\", origin, \"status\", [\"then\": \"landed\"])", summary: "Flies the picture from a rect [x, y, w, h] in the view's points (or an element id) to the centre of the element with id to along a parabola that bends elevation points (default 50) away from the target's side, growing to scale (default 2) halfway, in duration seconds (default 0.2, linear), then removes it and calls the on handler named then. size defaults to the target's size. With Reduce Motion it doesn't fly and calls then at once." }),
        ]));
    }

    static get theme() {
        return library('theme', () => new LoomLibrary("theme", "The view's live theme and backing scale as values, for documents that hand colours to a shader or a native renderer as numbers, key a cache by the theme, or snap to device pixels. Sources only, public; components and key update when the view's theme changes (light and dark, palette, accent), scale when the view moves to a screen with another backing scale.", null, null, [
            fn("components", ["color"], { parameterTypes: ["any"], kind: LoomFunction.Kind.source, returnType: "[number]?", example: "state ink = [0, 0, 0, 1] from theme.components(.text)", summary: "The sRGB [r, g, b, a] (0...1) of a colour (a theme token, a hex string, a light|dark pair, mixColors or color(...) value) resolved against the view's current theme, or a list of them for a list of colours: state inks = [] from theme.components([.text, .accent]). nil for a colour the theme doesn't know." }),
            fn("key", [], { kind: LoomFunction.Kind.source, returnType: "int", example: "state themeKey = 0 from theme.key()", summary: "An opaque integer that changes whenever the theme's colours, fonts or light/dark mode change, for cache keys such as a Media name. It is not stable across launches; compare it, never store it." }),
            fn("scale", [], { kind: LoomFunction.Kind.source, returnType: "double", example: "state scale = 2 from theme.scale()", summary: "The backing scale the view renders at (2 on Retina, 1 on a standard display), updated when its window moves to a screen with another one, for snapping positions to device pixels (floor(y * scale) / scale) or sizing a raster. Instead of a scale a library hands the document. Without a view (loom test) the state keeps its initial value." }),
        ]));
    }
    static pluginActions = new Map();
    static pluginQueries = new Map();
    static scopedPluginQueries = new Map();
    static environmentQueries = new Map();
    static pluginSources = new Map();

    static trimCharacters(text) {
        let string = Foundation.replacingOccurrences(text, '\u2028', '\n');
        for (;;) {
            if (string.length === 0) break;
            const scalar = string.codePointAt(0);
            if (!Foundation.isWhitespaceOrNewline(scalar)) break;
            string = string.slice(scalar > 0xffff ? 2 : 1);
        }
        while (string.length !== 0) {
            const last = lastCharacter(string);
            const start = string.length - last.length;
            let cut = -1;
            let offset = 0;
            for (const scalar of last) {
                if (Foundation.isWhitespaceOrNewline(scalar.codePointAt(0))) { cut = start + offset; break; }
                offset += scalar.length;
            }
            if (cut < 0) break;
            string = string.slice(0, cut);
        }
        return string;
    }

    static reduceMotionOverride = null;

    static reduceMotionSource = null;

    static get reduceMotion() {
        const o = LoomStandardLibrary.reduceMotionOverride;
        if (o !== null) return o;
        const source = LoomStandardLibrary.reduceMotionSource;
        return source !== null ? source.current() : false;
    }

    static minimumTickMs = 33.0;
    static clockFactory = null;

    static maximumClockIntervalSeconds = 9_000_000_000.0;

    static clock(intervalMs, aligned, fire) {
        const milliseconds = Math.max(LoomStandardLibrary.minimumTickMs, Number.isFinite(intervalMs) ? intervalMs : 1000);
        const interval = Math.min(milliseconds / 1000, LoomStandardLibrary.maximumClockIntervalSeconds);
        const factory = LoomStandardLibrary.clockFactory;
        if (factory !== null) return factory(interval * 1000, aligned, fire);
        const first = aligned ? interval - (wallClock.now() % interval) : interval;
        let cancelled = false;
        let next = DispatchTime.now() + first;
        const tick = () => {
            if (cancelled) return;
            if (!fire()) {
                cancelled = true;
                return;
            }
            const now = DispatchTime.now();
            next += interval;
            while (next <= now) next += interval;
            DispatchQueue.main.asyncAfter(next, tick);
        };
        DispatchQueue.main.asyncAfter(next, tick);
        return () => { cancelled = true; };
    }

    static get grouping() {
        grouping ??= new Foundation.NumberFormatter(LoomEnvironmentDefaults.locale, 'decimal');
        return grouping;
    }

    static get dateTimeFormatter() {
        dateTimeFormatter ??= LoomStandardLibrary.clockFormatter(true);
        return dateTimeFormatter;
    }

    static get timeFormatter() {
        timeFormatter ??= LoomStandardLibrary.clockFormatter(false);
        return timeFormatter;
    }

    static get dayFormatter() {
        dayFormatter ??= (() => {
            const f = LoomStandardLibrary.clockFormatter(true);
            f.setStyles('medium', 'none');
            return f;
        })();
        return dayFormatter;
    }

    static clockFormatter(includeDate, environment = Foundation.defaults.environment) {
        const name = environmentValue(environment, 'LOOM_CLOCK_LOCALE');
        const locale = name !== null && name.length !== 0 ? name : Foundation.defaults.locale;
        const f = new Foundation.DateFormatter(locale, Foundation.defaults.timeZone);
        f.setStyles(includeDate ? 'medium' : 'none', 'short');
        return f;
    }

    static resolvedCurrency(code) {
        const currencies = LoomStandardLibrary.currencies;
        const direct = currencies.get(code);
        if (direct !== undefined) return direct;
        if (/[a-z]/.test(code)) return currencies.get(code.toUpperCase()) ?? defaultCurrency;
        return defaultCurrency;
    }

    static currency(amount, code, trimZeros = false) {
        const c = LoomStandardLibrary.resolvedCurrency(code);
        let out = '';
        if (amount < 0) out += '-';
        if (c.left) {
            out += c.symbol;
            if (c.space) out += ' ';
        }
        const magnitude = Math.abs(amount);
        const whole = Math.floor(magnitude / c.unit);
        const digits = String(whole);
        if (whole < 1000) {
            out += digits;
        } else {
            const count = digits.length;
            for (let i = 0; i < count; i++) {
                if (i > 0 && (count - i) % 3 === 0) out += c.thousands;
                out += digits[i];
            }
        }
        if (c.digits > 0) {
            let fraction = String(magnitude % c.unit).padStart(c.digits, '0');
            if (trimZeros) {
                fraction = fraction.replace(/0+$/, '');
                if (fraction.length !== 0) out += c.decimal + fraction;
            } else {
                out += c.decimal + fraction;
            }
        }
        if (!c.left) {
            if (c.space) out += ' ';
            out += c.symbol;
        }
        return out;
    }

    static formatDateTime(date) {
        const S = LoomStandardLibrary;
        const text = S.clockText(S.dateTimeFormatter, date);
        return S.namingNearDay(date, () => S.clockText(S.dayFormatter, date), text, wallClock.now(), S.dateTimeFormatter.locale,
            Foundation.defaults.timeZone);
    }

    static namingNearDay(date, day, text, now = wallClock.now(), locale, timeZone) {
        const today = Foundation.dateComponents(now, timeZone), near = Foundation.dateComponents(date, timeZone);
        const dayNumber = c => Date.UTC(c.year, c.month - 1, 1) / 86_400_000 + c.day - 1;
        const distance = dayNumber(near) - dayNumber(today);
        if (!(distance >= -2 && distance <= 2)) return text;
        const tag = intlLocaleTag(locale);
        let name = new Intl.RelativeTimeFormat(tag, { numeric: 'auto', style: 'long' }).format(distance, 'day');
        if (name.length !== 0) {
            const first = String.fromCodePoint(name.codePointAt(0));
            name = first.toLocaleUpperCase(tag) + name.slice(first.length);
        }
        const countsDays = /\p{Nd}/u.test(name);
        if (countsDays) return text;
        const written = day();
        const range = text.indexOf(written);
        if (range < 0) return text;
        return text.slice(0, range) + name + text.slice(range + written.length);
    }

    static formatTime(date) { return LoomStandardLibrary.clockText(LoomStandardLibrary.timeFormatter, date); }

    static clockText(formatter, date) {
        const zone = LoomLocaleFormatters.formatterZone(Foundation.defaults.timeZone, date);
        if (formatter.timeZone !== zone) formatter.timeZone = zone;
        return formatter.string(date);
    }

    static formatNumber(value) {
        return LoomStandardLibrary.grouping.string(value) ?? String(value);
    }

    static localDayStart(year, month, day) {
        if (!(year >= 1 && year <= 9999) || !(month >= 1 && month <= 12) || !(day >= 1 && day <= 31)) return null;
        const start = Foundation.startOfDay(year, month, day, Foundation.defaults.timeZone);
        return start === null ? null : Math.trunc(start);
    }

    static formatDateParts(date, utc) {
        let components, offset;
        if (utc) {
            components = Foundation.dateComponents(date, 'GMT');
            offset = 0;
        } else {
            const tz = Foundation.defaults.timeZone;
            components = Foundation.dateComponents(date, tz);
            offset = Foundation.secondsFromGMT(tz, date);
        }
        return Value.record({
            year: Value.int(components.year),
            month: Value.int(components.month),
            day: Value.int(components.day),
            hour: Value.int(components.hour),
            minute: Value.int(components.minute),
            second: Value.int(components.second),
            weekday: Value.int(components.weekday),
            tzOffset: Value.int(offset),
        });
    }

    static formatBytes(n) {
        let v = Math.max(0, n);
        let i = 0;
        while (v >= 1024 && i < byteUnits.length - 1) {
            v /= 1024;
            i += 1;
        }
        if (i === 0) return `${Math.trunc(v)} B`;
        const tenths = rounded(v * 10);
        if (tenths < 9_007_199_254_740_992) {
            const whole = Math.trunc(tenths / 10);
            const frac = tenths % 10;
            return frac === 0 ? `${whole} ${byteUnits[i]}` : `${whole}.${frac} ${byteUnits[i]}`;
        }
        const r = tenths / 10;
        return (r === rounded(r) ? toFixed(r, 0) : toFixed(r, 1)) + ' ' + byteUnits[i];
    }

    static formatDuration(n) {
        const total = Math.trunc(Math.max(0, Math.min(n, 1e9)));
        const h = Math.trunc(total / 3600);
        const m = Math.trunc(total / 60) % 60;
        const s = total % 60;
        let out = '';
        if (h > 0) out += `${h}:${Math.trunc(m / 10)}${m % 10}`;
        else out += String(m);
        return out + `:${Math.trunc(s / 10)}${s % 10}`;
    }

    static localeName(args, name) {
        if (!(args.length >= 1 && args.length <= 2)) return Value.null;
        if (args[0].k !== K.string) return Value.null;
        const code = args[0].v;
        if (code.length === 0 || utf8Count(code) > 32) return Value.null;
        let locale;
        const option = args.length > 1 ? args[1] : Value.null;
        if (option.k === K.null) locale = LoomEnvironmentDefaults.locale;
        else if (option.k === K.string && option.v.length !== 0 && utf8Count(option.v) <= 64) locale = option.v;
        else return Value.null;
        const result = name(locale, code);
        if (result === null || result.length === 0) return Value.null;
        return Value.string(result);
    }

    static formatPercent(f, digits) {
        const pct = f * 100;
        if (digits === 0 && Math.abs(pct) < 9_007_199_254_740_992) {
            const r = roundedToNearestOrEven(pct);
            const integer = Math.trunc(r);
            if (integer === 0 && (r < 0 || Object.is(r, -0))) return '-0%';
            return `${integer}%`;
        }
        return format(percentFormats[digits], pct);
    }

    static digitsOnly(text) {
        if (isASCII(text)) return text.replace(/[^0-9]/g, '');
        return characters(text).filter(isAsciiDigitCharacter).join('');
    }

    static parseDigitNumber(text) {
        const source = isASCII(text) ? text.replace(/[^0-9]/g, '') : characters(text).filter(isAsciiDigitCharacter).join('');
        const digits = source.slice(0, 18);
        return digits.length > 0 ? Number(digits) : null;
    }

    static withoutEmoji(text) {
        if (isASCII(text)) return text;
        return characters(text).filter(ch => !LoomStandardLibrary.isOnlyEmoji(ch)).join('');
    }

    static resumes(args, call, i) {
        const previous = call.previous;
        if (previous == null) return false;
        const a = i < previous.length ? previous[i] : Value.null;
        const b = i < args.length ? args[i] : Value.null;
        return a.equals(b);
    }

    static date(args) {
        const n = args.length > 0 ? args[0].asDouble : null;
        if (n === null || !Number.isFinite(n) || !(Math.abs(n) < 1e12)) return null;
        return (n - referenceDate) + referenceDate;
    }

    static isOnlyEmoji(character) {
        let needsVariationSelector = false;
        let takesSkinTone = false;
        for (const s of character) {
            const scalar = s.codePointAt(0);
            if (needsVariationSelector) {
                if (!(scalar === 0xfe0f || (takesSkinTone && emojiModifierPattern.test(s)))) return false;
                needsVariationSelector = false;
                continue;
            }
            takesSkinTone = emojiModifierBasePattern.test(s);
            if (!LoomStandardLibrary.isEmojiScalar(scalar) && LoomStandardLibrary.mayBeEmojiScalar(scalar)) {
                needsVariationSelector = true;
            } else if (!LoomStandardLibrary.isEmojiScalar(scalar) && scalar !== 0x200d) {
                return false;
            }
        }
        return !needsVariationSelector;
    }

    static isEmojiScalar(scalar) {
        const s = String.fromCodePoint(scalar);
        if (emojiPattern.test(s) && emojiPresentationPattern.test(s)) return true;
        const v = scalar;
        const within = (a, b) => v >= a && v <= b;
        if (within(0x1F600, 0x1F64F) || within(0x1F300, 0x1F5FF) || within(0x1F680, 0x1F6FF) || within(0x1F1E6, 0x1F1FF) ||
            within(0xE0020, 0xE007F) || within(0xFE00, 0xFE0F) || within(0x1F900, 0x1F9FF) || within(0x1F018, 0x1F0F5) ||
            within(0x1F200, 0x1F270) || within(9100, 9300) || within(8400, 8447) || v === 0x1F004 || v === 0x1F18E ||
            within(0x1F191, 0x1F19A) || v === 0x1F5E8 || within(0x1FA70, 0x1FA73) || within(0x1FA78, 0x1FA7A) ||
            within(0x1FA80, 0x1FA82) || within(0x1FA90, 0x1FA95) || v === 0x1F382 || v === 0x1FAF1 || v === 0x1FAF2) return true;
        switch (v) {
            case 0x2603: case 0x265F: case 0x267E: case 0x2692: case 0x26C4: case 0x26C8: case 0x26CE: case 0x26CF:
            case 0x26E9: case 0x2705: case 0x270A: case 0x270B: case 0x2728: case 0x274E: case 0x274C: case 0x27B0: case 0x27BF:
                return true;
        }
        return within(0x26D1, 0x26D3) || within(0x26F0, 0x26F9) || within(0x2753, 0x2755) || within(0x2795, 0x2797);
    }

    static mayBeEmojiScalar(scalar) {
        const v = scalar;
        const within = (a, b) => v >= a && v <= b;
        if (v === 0x2A || v === 0x23 || within(0x30, 0x39) || v === 0xA9 || v === 0xAE || within(0x2600, 0x26FF) ||
            within(0x2700, 0x27BF) || within(0x1F100, 0x1F1FF)) return true;
        switch (v) {
            case 0x203C: case 0x2049: case 0x2122: case 0x21A9: case 0x21AA: case 0x2139: case 0x2328: case 0x231A: case 0x231B:
            case 0x24C2: case 0x25AA: case 0x25AB: case 0x25B6: case 0x25C0: case 0x2934: case 0x2935: case 0x2B50: case 0x2B55:
            case 0x3030: case 0x3297: case 0x3299:
                return true;
        }
        return within(0x2194, 0x2199) || within(0x25FB, 0x25FE) || within(0x2B05, 0x2B07) || within(0x2B1B, 0x2B1E);
    }

    static implement(l) {
        const S = LoomStandardLibrary;
        const plugins = [...S.p2d.functions, ...S.g3d.functions, ...S.audio.functions, ...S.scroll.functions, ...S.haptic.functions, ...S.effects.functions];
        for (const f of plugins) {
            const name = f.name;
            switch (f.kind) {
                case LoomFunction.Kind.action: l.implementAction(name, (args, call) => { S.pluginActions.get(name)?.(args, call); }); break;
                case LoomFunction.Kind.pure: l.implement(name, args => S.pluginQueries.get(name)?.(args) ?? Value.null); break;
                case LoomFunction.Kind.source: l.implementSource(name, (args, call, emit) => S.pluginSources.get(name)?.(args, call, emit) ?? (() => {})); break;
                case LoomFunction.Kind.async: break;
            }
        }
        l.implementSource('time.tick', (args, call, emit) => {
            const limit = Math.max(0, args.length > 1 ? (args[1].asInt ?? 0) : 0);
            const running = args.length > 3 ? args[3].isTruthy : true;
            const resume = S.resumes(args, call, 2);
            let count = resume ? Math.max(0, call.current.asInt ?? 0) : 0;
            if (!resume) emit(Value.int(0));
            const cap = limit > 0 ? limit : Number.MAX_SAFE_INTEGER;
            if (!(running && count < cap)) return () => {};
            return S.clock(args.length > 0 ? (args[0].asDouble ?? 1000) : 1000, false, () => {
                count += 1;
                emit(Value.int(count));
                return count < cap;
            });
        });
        l.implement('motion.springRemaining', args => {
            if (!(args.length >= 3)) return Value.null;
            const t = args[0].asDouble, omega = args[1].asDouble, damping = args[2].asDouble;
            if (t === null || omega === null || damping === null) return Value.null;
            return Value.double(new LoomSpringCurve(omega, damping).remaining(t));
        });
        l.implement('motion.springImpulse', args => {
            if (!(args.length >= 3)) return Value.null;
            const t = args[0].asDouble, omega = args[1].asDouble, damping = args[2].asDouble;
            if (t === null || omega === null || damping === null) return Value.null;
            return Value.double(new LoomSpringCurve(omega, damping).impulse(t));
        });
        l.implement('motion.springSettle', args => {
            if (!(args.length >= 4)) return Value.null;
            const distance = args[0].asDouble, tolerance = args[1].asDouble, omega = args[2].asDouble, damping = args[3].asDouble;
            if (distance === null || tolerance === null || omega === null || damping === null) return Value.null;
            const rate = args.length > 4 ? (args[4].asDouble ?? 120) : 120;
            const limit = args.length > 5 ? (args[5].asDouble ?? 2) : 2;
            return Value.double(new LoomSpringCurve(omega, damping).settlingTime(distance, tolerance, rate, limit));
        });
        l.implement('motion.ease', args => {
            const t = args.length > 0 ? args[0].asDouble : null;
            if (t === null || !Number.isFinite(t)) return Value.null;
            const timing = LoomTiming.parse(args.length > 1 ? args[1] : Value.string('linear')) ?? LoomTiming.named('linear');
            return Value.double(new LoomTimingCurve(timing).value(t));
        });
        l.implement('motion.springSamples', args => {
            if (!(args.length >= 6)) return Value.null;
            const from = args[0].asDouble, to = args[1].asDouble, omega = args[2].asDouble, damping = args[3].asDouble;
            const count = args[4].asInt, duration = args[5].asDouble;
            if (from === null || to === null || omega === null || damping === null || count === null || duration === null || !Number.isFinite(duration)) return Value.null;
            const n = Math.max(2, Math.min(LoomKeyframes.maxFrames, count));
            const spring = new LoomSpringCurve(omega, damping);
            const out = [];
            for (let i = 0; i < n; i++) {
                out.push(i === n - 1 ? Value.double(to) : Value.double(to + (from - to) * spring.remaining(i / (n - 1) * duration)));
            }
            return Value.list(out);
        });
        const themeReader = origin => origin != null && typeof origin.loomObserveTheme === 'function' && typeof origin.loomColorComponents === 'function' ? origin : null;
        l.implementSource('theme.key', (_args, call, emit) => {
            const reader = themeReader(call.origin);
            if (reader === null) {
                emit(Value.null);
                return () => {};
            }
            emit(reader.loomThemeKey);
            return reader.loomObserveTheme(() => emit(reader.loomThemeKey));
        });
        l.implementSource('theme.scale', (_args, call, emit) => {
            const reader = themeReader(call.origin);
            if (reader === null) return () => {};
            emit(reader.loomBackingScale);
            return reader.loomObserveTheme(() => emit(reader.loomBackingScale));
        });
        l.implementSource('theme.components', (args, call, emit) => {
            const color = args.length > 0 ? args[0] : Value.null;
            const reader = themeReader(call.origin);
            if (reader === null) {
                emit(Value.null);
                return () => {};
            }
            emit(reader.loomColorComponents(color));
            return reader.loomObserveTheme(() => emit(reader.loomColorComponents(color)));
        });
        l.implementSource('motion.reduced', (_args, _call, emit) => {
            emit(Value.bool(S.reduceMotion));
            const source = S.reduceMotionSource;
            return source !== null ? source.observe(() => emit(Value.bool(S.reduceMotion))) : () => {};
        });
        l.implementSource('time.now', (args, _call, emit) => {
            emit(Value.double(wallClock.now()));
            if (!(args.length < 2 || args[1].isTruthy)) return () => {};
            return S.clock(args.length > 0 ? (args[0].asDouble ?? 1000) : 1000, true, () => {
                emit(Value.double(wallClock.now()));
                return true;
            });
        });
        l.implementAction('time.cancelAwaits', (_args, call) => { call.cancelPendingAwaits(); });
        l.implement('time.media', _args => Value.double(LoomTraceClock.uptime()));
        l.implement('time.tzOffset', args => {
            const at = S.date(args) ?? wallClock.now();
            return Value.int(Foundation.secondsFromGMT(Foundation.defaults.timeZone, at));
        });
        l.implement('time.dayStart', args => {
            if (args.length !== 3) return Value.null;
            const year = args[0].asInt, month = args[1].asInt, day = args[2].asInt;
            if (year === null || month === null || day === null) return Value.null;
            const start = S.localDayStart(year, month, day);
            return start === null ? Value.null : Value.int(start);
        });
        l.implement('time.dateParts', args => {
            const at = S.date(args);
            if (at === null) return Value.null;
            const utc = args.length > 1 ? args[1].isTruthy : false;
            return S.formatDateParts(at, utc);
        });
        l.implementAsync('time.sleep', (args, call) => {
            const raw = args.length > 0 ? (args[0].asDouble ?? 0) : 0;
            const ms = Number.isFinite(raw) ? Math.max(0, Math.min(3_600_000, raw)) : 0;
            if (ms <= 0) {
                call.reply(Value.bool(true));
                return;
            }
            const item = new DispatchWorkItem(() => call.reply(Value.bool(true)));
            call.onCancel(() => item.cancel());
            DispatchQueue.main.asyncAfter(DispatchTime.now() + ms / 1000.0, item);
        });
        l.implementSource('time.frame', (args, call, emit) => {
            const running = args.length > 2 ? args[2].isTruthy : true;
            const resume = S.resumes(args, call, 1);
            let elapsed = resume ? Math.max(0, call.current.asFiniteDouble ?? 0) : 0;
            if (!resume) emit(Value.int(0));
            const exact = args.length > 3 ? args[3].isTruthy : false;
            const driver = call.origin != null && typeof call.origin.loomFrames === 'function' ? call.origin : null;
            if (!running || driver === null) return () => {};
            return driver.loomFrames(args.length > 0 ? (args[0].asDouble ?? 0) : 0, dt => {
                if (!(dt > 0)) return;
                elapsed += Math.min(dt, 0.25) * 1000;
                const whole = rounded(elapsed);
                emit(exact ? Value.double(elapsed) : (whole <= Number.MAX_SAFE_INTEGER ? Value.int(whole) : Value.double(whole)));
            });
        });
        l.implement('format.dateTime', args => {
            const d = S.date(args);
            return d === null ? Value.null : Value.string(S.formatDateTime(d));
        });
        l.implement('format.currency', args => {
            if (!(args.length === 2 || args.length === 3)) return Value.null;
            const amount = args[0].asInt;
            if (amount === null) return Value.null;
            return Value.string(S.currency(amount, args[1].text, args.length === 3 && args[2].isTruthy));
        });
        l.implement('format.time', args => {
            const d = S.date(args);
            return d === null ? Value.null : Value.string(S.formatTime(d));
        });
        l.implement('text.digits', args => Value.string(S.digitsOnly(args.length > 0 ? args[0].text : '')));
        l.implement('text.withoutEmoji', args => Value.string(S.withoutEmoji(args.length > 0 ? args[0].text : '')));
        for (const name of ['text.drawingSize', 'text.measure', 'text.frames', 'text.containerSize', 'text.size', 'text.clusters', 'text.lines', 'text.font', 'text.ink']) {
            l.implement(name, _args => Value.null);
        }
        l.implement('text.glyphCount', args => {
            const n = LoomTextMeasure.glyphCount(args.length > 0 ? args[0].text : '');
            return n === null || n === undefined ? Value.null : Value.int(n);
        });
        l.implement('text.rightToLeft', args => Value.bool(LoomTextDirection.isRightToLeft(args.length > 0 ? args[0].text : '')));
        l.implement('text.trimCharacters', args => {
            if (!(args.length === 1 && args[0].k === K.string && utf16Count(args[0].v) <= 65_536)) return Value.null;
            return Value.string(S.trimCharacters(args[0].v));
        });
        l.implement('text.find', args => {
            if (!(args.length === 2 && args[0].k === K.string && args[1].k === K.string)) return Value.null;
            const text = args[0].v, target = args[1].v;
            if (target.length === 0 || utf16Count(text) > 65_536 || utf16Count(target) > 65_536) return Value.null;
            const offset = characterRangeOf(text, target);
            return offset === null ? Value.null : Value.int(offset);
        });
        l.implement('text.replacing', args => {
            if (!(args.length === 3 && args[0].k === K.string && args[1].k === K.string && args[2].k === K.string)) return Value.null;
            const text = args[0].v, target = args[1].v, replacement = args[2].v;
            if (utf16Count(text) > 65_536 || utf16Count(target) > 65_536 || utf16Count(replacement) > 65_536) return Value.null;
            if (target.length === 0) return Value.string(text);
            const result = Foundation.replacingOccurrences(text, target, replacement);
            return utf16Count(result) <= 65_536 ? Value.string(result) : Value.null;
        });
        l.implement('text.double', args => {
            if (!(args.length === 1 && args[0].k === K.string && utf8Count(args[0].v) <= 1024)) return Value.null;
            const value = parseDouble(args[0].v);
            if (value === null || !Number.isFinite(value)) return Value.null;
            return Value.double(value);
        });
        l.implement('format.double', args => {
            if (args.length !== 1) return Value.null;
            const value = args[0].asDouble;
            if (value === null || !Number.isFinite(value)) return Value.null;
            return Value.string(doubleText(value));
        });
        l.implement('format.languageName', args => S.localeName(args, (locale, code) => Foundation.languageName(locale, code)));
        l.implement('format.regionName', args => S.localeName(args, (locale, code) => Foundation.regionName(locale, code)));
        l.implement('format.scriptName', args => S.localeName(args, (locale, code) => Foundation.scriptName(locale, code)));
        l.implement('text.number', args => {
            const n = S.parseDigitNumber(args.length > 0 ? args[0].text : '');
            return n === null ? Value.null : Number.isSafeInteger(n) ? Value.int(n) : Value.double(n);
        });
        l.implement('format.bytes', args => {
            const n = args.length > 0 ? args[0].asDouble : null;
            if (n === null || !Number.isFinite(n)) return Value.null;
            return Value.string(S.formatBytes(n));
        });
        l.implement('format.duration', args => {
            const n = args.length > 0 ? args[0].asDouble : null;
            if (n === null || !Number.isFinite(n)) return Value.null;
            return Value.string(S.formatDuration(n));
        });
        l.implement('format.number', args => {
            if (args.length > 0 && args[0].k === K.int) return Value.string(S.formatNumber(args[0].v));
            const n = args.length > 0 ? args[0].asDouble : null;
            if (n === null || !Number.isFinite(n) || !(Math.abs(n) < 1e18)) return Value.null;
            return Value.string(S.formatNumber(rounded(n)));
        });
        l.implement('format.percent', args => {
            const f = args.length > 0 ? args[0].asDouble : null;
            if (f === null || !Number.isFinite(f)) return Value.null;
            const digits = Math.max(0, Math.min(4, args.length > 1 ? (args[1].asInt ?? 0) : 0));
            return Value.string(S.formatPercent(f, digits));
        });
    }
}
