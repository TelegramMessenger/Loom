export class LoomOpacityFollow {
    static next(value, shown, held) {
        if (!(value !== 1 || held.value !== null)) return null;
        held.value = value === 1 ? null : value;
        return shown() === value ? null : value;
    }
}
