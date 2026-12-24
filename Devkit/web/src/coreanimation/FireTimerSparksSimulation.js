import { LoomPoint } from '../geometry/LoomGeometry.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export class LoomFireTimerSpark {
    constructor(position, velocity, birth, lifetime) {
        this.position = position;
        this.velocity = velocity;
        this.birth = birth;
        this.lifetime = lifetime;
    }
    clone() { return new LoomFireTimerSpark(this.position.clone(), this.velocity, this.birth, this.lifetime); }
    equals(o) {
        return o instanceof LoomFireTimerSpark && this.position.equals(o.position) && this.velocity.equals(o.velocity) &&
            this.birth === o.birth && this.lifetime === o.lifetime;
    }

    opacity(time) {
        const remaining = smax(0, 1 - (time - this.birth) / this.lifetime);
        return remaining * remaining;
    }
}

export class LoomFireTimerSparksSimulation {
    constructor() {
        this.particles = [];
        this.previousTime = null;
        this.birthRemainder = 0;
    }

    clone() {
        const s = new LoomFireTimerSparksSimulation();
        s.particles = this.particles.map(p => p.clone());
        s.previousTime = this.previousTime;
        s.birthRemainder = this.birthRemainder;
        return s;
    }

    advance(time, head, angle, random, speedRandom) {
        const elapsed = this.previousTime !== null ? time - this.previousTime : 1 / 60;
        const step = smin(1 / 20, smax(0, elapsed));
        this.previousTime = time;
        this.particles = this.particles.filter(p => !(time - p.birth > p.lifetime));
        for (const particle of this.particles) {
            const velocity = particle.velocity;
            particle.position = new LoomPoint(particle.position.x + velocity.x * step, particle.position.y + velocity.y * step);
        }

        this.birthRemainder += step * 60;
        const births = Math.trunc(this.birthRemainder);
        this.birthRemainder -= births;
        for (let i = 0; i < births; i++) {
            const offset = (random(140) - 40) * Math.PI / 180;
            const direction = angle - Math.PI / 2 + offset;
            const speed = (20 + speedRandom() / 4294967295 * 4) * 0.3;
            const lifetime = 0.4 + random(100) * 0.01;
            const velocity = new LoomPoint(Math.cos(direction) * speed, Math.sin(direction) * speed);
            this.particles.push(new LoomFireTimerSpark(new LoomPoint(head.x, head.y), velocity, time, lifetime));
        }
    }
}
