let inodes = 1;

export class MemFile {
    constructor(data = new Uint8Array(0)) {
        this.ino = inodes++;
        this.data = data;
        this.size = data.length;
        this.mtime = BigInt(Date.now()) * 1000000n;
        this.onchange = null;
    }

    bytes() { return this.data.subarray(0, this.size); }

    own() {
        if (!this.shared) return;
        this.data = this.data.slice(0, this.size);
        this.shared = false;
    }

    reserve(length) {
        this.own();
        if (length <= this.data.length) return;
        const grown = new Uint8Array(Math.max(length, this.data.length * 2, 64));
        grown.set(this.data.subarray(0, this.size));
        this.data = grown;
    }

    write(at, bytes) {
        this.reserve(at + bytes.length);
        if (at > this.size) this.data.fill(0, this.size, at);
        this.data.set(bytes, at);
        this.size = Math.max(this.size, at + bytes.length);
        this.touch();
    }

    truncate(length) {
        this.own();
        if (length > this.size) {
            this.reserve(length);
            this.data.fill(0, this.size, length);
        }
        this.size = length;
        this.touch();
    }

    touch() {
        this.mtime = BigInt(Date.now()) * 1000000n;
        if (this.onchange) this.onchange(this);
    }
}

export class MemDir {
    constructor() {
        this.ino = inodes++;
        this.entries = new Map();
        this.mtime = BigInt(Date.now()) * 1000000n;
    }

    walk(path, create = false) {
        let node = this;
        for (const part of path.split('/')) {
            if (part === '' || part === '.') continue;
            if (!(node instanceof MemDir)) return null;
            let next = node.entries.get(part);
            if (!next) {
                if (!create) return null;
                next = new MemDir();
                node.entries.set(part, next);
            }
            node = next;
        }
        return node;
    }

    put(path, data) {
        const parts = path.split('/').filter(p => p !== '');
        const name = parts.pop();
        const dir = this.walk(parts.join('/'), true);
        const file = data instanceof MemFile ? data : new MemFile(data);
        dir.entries.set(name, file);
        return file;
    }

    read(path) {
        const node = this.walk(path);
        return node instanceof MemFile ? node.bytes() : null;
    }
}
