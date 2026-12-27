// Loaded once by GameState on mobile Web. read() returns degrees (right edge
// down is positive), a setup/error state, or null while samples are stale.
window.ludaoTilt = (() => {
    const rad = Math.PI / 180;
    let state = "off";
    let angle = null;
    let lastSample = 0;
    let lastOrientation = -Infinity;
    let generation = 0;

    function reset() {
        angle = null;
        lastSample = performance.now();
        lastOrientation = -Infinity;
    }

    // Sensor axes follow the natural screen orientation, even in landscape.
    function record(x, y) {
        const rotation = (screen.orientation?.angle ?? window.orientation ?? 0) * rad;
        const lateral = x * Math.cos(rotation) - y * Math.sin(rotation);
        angle = Math.asin(Math.max(-1, Math.min(1, lateral))) / rad;
        lastSample = performance.now();
    }

    function orientation({ beta, gamma }) {
        if (!Number.isFinite(beta) || !Number.isFinite(gamma)) return;
        record(Math.sin(gamma * rad) * Math.cos(beta * rad), -Math.sin(beta * rad));
        lastOrientation = lastSample;
    }

    // Some browsers expose only motion. Android reports proper acceleration,
    // whereas iOS reports gravity with the opposite sign.
    const apple = /iPad|iPhone|iPod/.test(navigator.userAgent) ||
        (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1);
    function motion({ accelerationIncludingGravity: g }) {
        if (!g || performance.now() - lastOrientation < 250) return;
        if (![g.x, g.y, g.z].every(Number.isFinite)) return;
        const length = Math.hypot(g.x, g.y, g.z);
        if (length < 0.25) return;
        const scale = (apple ? 1 : -1) / length;
        record(g.x * scale, g.y * scale);
    }

    function clearGesture() {
        window.removeEventListener("pointerup", request, true);
        window.removeEventListener("touchend", request, true);
        window.removeEventListener("click", request, true);
    }

    function listen() {
        clearGesture();
        reset();
        state = "listening";
        window.addEventListener("deviceorientation", orientation);
        window.addEventListener("devicemotion", motion);
        document.addEventListener("visibilitychange", reset);
    }

    const permissionAPI = [window.DeviceOrientationEvent, window.DeviceMotionEvent]
        .find(api => typeof api?.requestPermission === "function");
    async function request() {
        if (state !== "gesture") return;
        const session = generation;
        state = "permission";
        let allowed = false;
        try {
            allowed = await permissionAPI.requestPermission() === "granted";
        } catch (error) {
            if (session === generation && error.name === "NotAllowedError") {
                state = "gesture";
                return;
            }
        }
        if (session !== generation) return;
        if (allowed) listen();
        else {
            clearGesture();
            state = "denied";
        }
    }

    function stop() {
        generation++;
        state = "off";
        clearGesture();
        window.removeEventListener("deviceorientation", orientation);
        window.removeEventListener("devicemotion", motion);
        document.removeEventListener("visibilitychange", reset);
    }

    function start() {
        stop();
        if (!window.isSecureContext) state = "insecure";
        else if (!window.DeviceOrientationEvent && !window.DeviceMotionEvent) state = "unsupported";
        else if (!permissionAPI) listen();
        else {
            // Godot may process touch input after transient activation expires.
            // Request directly inside the browser's gesture handler in that case.
            state = "gesture";
            window.addEventListener("pointerup", request, true);
            window.addEventListener("touchend", request, true);
            window.addEventListener("click", request, true);
            if (navigator.userActivation?.isActive) request();
        }
    }

    function read() {
        if (state !== "listening") return state;
        if (document.hidden) return null;
        const age = performance.now() - lastSample;
        if (age > 2500) return "timeout";
        if (angle === null) return "waiting";
        return age < 500 ? angle : null;
    }

    return { start, stop, read };
})();
