import { LoomHost, loadBundle } from './host.js';

const status = document.getElementById('status');
const params = new URLSearchParams(location.search);

async function boot() {
    const root = await loadBundle(params.get('bundle') ?? 'build/app.bin');
    const args = [];
    const screen = params.get('screen');
    if (screen) args.push(screen.startsWith('/') ? screen : `/app/${screen}`);
    for (const flag of ['mock', 'scenario', 'theme', 'prelude']) if (params.has(flag)) args.push(`--${flag}`, params.get(flag));
    if (params.has('verbose')) args.push('--verbose');
    const host = new LoomHost({ canvas: document.getElementById('screen'), root, args });
    window.loom = host;
    await host.useScript();
    await new Promise(r => requestAnimationFrame(r));
    if (!host.start()) throw new Error('Loom could not open the screen; see the console.');
    status.remove();
}

boot().catch(error => {
    status.className = 'error';
    status.textContent = String(error?.stack ?? error);
    console.error(error);
});
