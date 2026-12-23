import { Value, K } from './Value.js';

export class LoomSecretEdit {
    static report$_$kind(text, kind = Value.string('type')) {
        return Value.record({ kind, length: Value.int(text.length) });
    }

    static report$_(value) {
        if (value.k !== K.record) return LoomSecretEdit.report$_$kind(value.text);
        const fields = value.v;
        const code = fields.get('code');
        if (code !== null && code !== undefined) return LoomSecretEdit.report$_$kind(code.text, fields.get('kind') ?? Value.string('type'));
        return LoomSecretEdit.report$_$kind(fields.get('text')?.text ?? '');
    }

    static report(x, kind) {
        return x instanceof Value ? LoomSecretEdit.report$_(x) : LoomSecretEdit.report$_$kind(x, kind);
    }
}
