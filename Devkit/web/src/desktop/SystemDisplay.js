import { LoomStandardLibrary } from '../core/LoomStandardLibrary.js';
import { LoomDisplaySettings } from '../core/DisplaySettings.js';
import { GlassSetting } from './Glass.js';
import { H } from './host.js';

let settings = null;

export class SystemDisplay {
    static get settings() {
        return settings ??= new LoomDisplaySettings(() => LoomStandardLibrary.reduceMotion, () => GlassSetting.reducesTransparency);
    }

    static stop = null;

    static follow(reduceTransparency, observe) {
        GlassSetting.reducesTransparency = reduceTransparency();
        SystemDisplay.settings.refresh();
        SystemDisplay.stop?.();
        SystemDisplay.stop = observe(() => {
            GlassSetting.reducesTransparency = reduceTransparency();
            SystemDisplay.settings.refresh();
            H.loom_host_redraw();
        });
    }

    static adopt(runtime, state) {
        if (!(!state.has(LoomDisplaySettings.motionSlot) && !state.has(LoomDisplaySettings.transparencySlot))) return;
        SystemDisplay.settings.adopt(runtime);
    }
}
