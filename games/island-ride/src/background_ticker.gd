## Keeps the web build running while its tab is hidden or covered: the browser then delivers no animation frames, so the
## game loop and the training clock would stand still. A worker timer (not throttled like page timers) runs the pending
## frame callbacks instead.
class_name BackgroundTicker
extends RefCounted

const SCRIPT := """
(() => {
	if (window.vspinTicker) return;
	const native = window.requestAnimationFrame.bind(window);
	const pending = new Set();
	window.requestAnimationFrame = (callback) => {
		const run = (time) => { if (pending.delete(run)) callback(time); };
		pending.add(run);
		return native(run);
	};
	const source = URL.createObjectURL(new Blob(['setInterval(() => postMessage(0), 100)'], { type: 'text/javascript' }));
	window.vspinTicker = new Worker(source);
	// snapshot: a frame callback requests the next frame, which must wait for the next tick
	window.vspinTicker.onmessage = () => { if (document.hidden) [...pending].forEach((run) => run(performance.now())); };
})();
"""


static func install() -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval(SCRIPT, true)
