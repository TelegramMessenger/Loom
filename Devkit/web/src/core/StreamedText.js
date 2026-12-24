function isDigitUnit(unit) {
    return (unit >= 48 && unit <= 57) || (unit >= 0x660 && unit <= 0x669) || (unit >= 0x6F0 && unit <= 0x6F9);
}

function outline(text) {
    const result = [];
    let run = [];
    let hasDigit = false;
    const closeRun = () => {
        if (hasDigit) result.push(0); else result.push(...run);
        run = [];
        hasDigit = false;
    };
    for (let i = 0; i < text.length; i++) {
        const unit = text.charCodeAt(i);
        const isDigit = isDigitUnit(unit);
        if (isDigit || unit === 46 || unit === 44 || unit === 58 || unit === 0x66B || unit === 0x66C) {
            run.push(unit);
            hasDigit = hasDigit || isDigit;
        } else {
            closeRun();
            result.push(unit);
        }
    }
    closeRun();
    return result;
}

export class LoomStreamedText {
    static sharedPrefix(old, next) {
        let prefix = 0;
        const limit = Math.min(old.length, next.length);
        while (prefix < limit && old.charCodeAt(prefix) === next.charCodeAt(prefix)) prefix += 1;
        if (prefix < old.length) {
            while (prefix > 0 && next.charCodeAt(prefix - 1) !== 32) prefix -= 1;
        }
        return prefix;
    }

    static isNumericUpdate(old, next) {
        if (old === next) return false;
        const a = outline(old), b = outline(next);
        return a.length === b.length && a.every((u, i) => u === b[i]);
    }
}
