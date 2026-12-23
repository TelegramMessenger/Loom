export class Bench {
    constructor(name) {
        throw new Error(`Bench ${name}: benchmarks are not part of the JS port`);
    }
}

export class Usage {
    constructor() {
        this.seconds = 0.0;
        this.cycles = 0;
        this.instructions = 0;
        this.peakMegabytes = 0.0;
    }
}
