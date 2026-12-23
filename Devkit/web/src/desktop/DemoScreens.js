import { Value } from '../core/Value.js';
import { compareStrings, sortBy } from '../core/swift.js';
import { Options } from './Options.js';
import { FS } from './host.js';

export class DemoScreens {
    static list(base) {
        let screens = [{ title: 'Welcome', file: FS.join(base, 'demo/welcome.loom') }, { title: 'Text input', file: FS.join(base, 'demo/input.loom') }, { title: 'Liquid Glass', file: FS.join(base, 'demo/glass.loom') }];
        screens.push({ title: 'Modals and popovers', file: FS.join(base, 'demo/cards.loom') });
        if (FS.exists(FS.join(base, 'assets/prelude/prelude.loom'))) {
            const known = Options.defaults(FS.join(base, 'fixtures/desktop.json'));
            const found = [...known].map(([key, value]) => ({ title: value.title ?? key, file: FS.join(base, `fixtures/${key}.loom`) }));
            screens = sortBy(found, (a, b) => compareStrings(a.title, b.title) < 0).concat(screens);
        }
        return screens;
    }

    static value(screens) {
        return Value.list(screens.map((s, offset) => Value.record(new Map([['id', Value.int(offset)], ['title', Value.string(s.title)], ['detail', Value.string(FS.lastPathComponent(s.file))]]))));
    }
}
