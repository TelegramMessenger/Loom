class Field {
    constructor(label, value) {
        this.label = label;
        this.value = value;
    }
    clone() { return new Field(this.label, this.value); }
    equals(o) { return o instanceof Field && this.label === o.label && this.value === o.value; }
}

const units = Object.freeze(['Hours', 'Minutes', 'Seconds']);

export class LoomTimePickerSpeech {
    static Field = Field;

    constructor(time, label, localized) {
        const name = (word) => {
            const key = 'VoiceOver.Common.' + word;
            const text = localized(key);
            if (text == null || text === key) return word;
            return text;
        };
        this.label = label.length === 0 ? name('Time') : label;
        this.value = time.digits.join(':');
        const fields = time.fields;
        this.fields = [];
        for (let i = 0; i < Math.min(units.length, fields.length); i++) this.fields.push(new Field(name(units[i]), String(fields[i])));
    }

    clone() {
        const s = Object.create(LoomTimePickerSpeech.prototype);
        s.label = this.label;
        s.value = this.value;
        s.fields = this.fields.slice();
        return s;
    }

    equals(o) {
        return o instanceof LoomTimePickerSpeech && this.label === o.label && this.value === o.value
            && this.fields.length === o.fields.length && this.fields.every((f, i) => f.equals(o.fields[i]));
    }

    field(index) { return index >= 0 && index < this.fields.length ? this.fields[index] : null; }
}
