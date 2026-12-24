import { CGPoint, CGSize, CGRect } from './geometry.js';
import { rounded } from './swift.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export class ModalContainerLayout {
    constructor(container, bordered, footerHeight) {
        this.container = container.clone();
        this.clip = ModalContainerLayout.clip(container.size, bordered);
        this.footer = ModalContainerLayout.footer(footerHeight, this.clip.size);
    }

    clone() { return Object.assign(Object.create(ModalContainerLayout.prototype), { container: this.container.clone(), clip: this.clip.clone(), footer: this.footer.clone() }); }
    equals(o) { return o instanceof ModalContainerLayout && this.container.equals(o.container) && this.clip.equals(o.clip) && this.footer.equals(o.footer); }

    get content() { return new CGRect(CGPoint.zero, this.clip.size); }

    static contentSize(requested) {
        return new CGSize(smax(requested.width, 2), smax(requested.height, 2));
    }

    static containerSize(content, bordered) {
        return bordered ? new CGSize(content.width + 2, content.height + 2) : content.clone();
    }

    static clip(container, bordered) {
        const bounds = new CGRect(CGPoint.zero, container);
        return bordered ? bounds.insetBy(1, 1) : bounds;
    }

    static footer(requested, clip) {
        const height = smin(requested, clip.height);
        return new CGRect(0, clip.height - height, clip.width, height);
    }

    static centered(size, bounds) {
        return new CGRect(rounded((bounds.width - size.width) / 2), rounded((bounds.height - size.height) / 2), size.width, size.height);
    }
}
