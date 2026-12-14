## Floating mini window with the key figures (web build only): a Document Picture-in-Picture window (Chrome/Edge) that
## stays on top. While it is open, the game loop is also driven by that window's animation frames, so the ride and the
## training clock keep running when the game tab is hidden.
##   rows(values)   pure: which figures are shown, as [[caption, text], …] (tests)
##   toggle()       open or close; needs a recent click or key press (browser rule)
##   show_values    hand over the figures, at most every UPDATE_S
class_name MiniWindow
extends RefCounted

const UPDATE_S := 0.25
const SCRIPT := """
(() => {
	if (window.vspinMini) return;
	const mini = { win: null, rows: [] };
	const nativeFrame = window.requestAnimationFrame.bind(window);
	const render = () => {
		if (!mini.win) return;
		const body = mini.win.document.body;
		body.textContent = '';
		for (const [caption, value] of mini.rows) {
			const cell = mini.win.document.createElement('div');
			const small = mini.win.document.createElement('small');
			const big = mini.win.document.createElement('b');
			small.textContent = caption;
			big.textContent = value;
			cell.append(small, big);
			body.append(cell);
		}
	};
	mini.update = (rows) => { mini.rows = rows; render(); };
	mini.toggle = async () => {
		if (mini.win) { mini.win.close(); return; }
		const win = await window.documentPictureInPicture.requestWindow({ width: 340, height: 260 });
		const style = win.document.createElement('style');
		style.textContent = 'body{margin:0;padding:10px;background:#10141c;color:#fff;font-family:sans-serif;'
			+ 'display:grid;grid-template-columns:1fr 1fr;gap:6px 14px;align-content:start;font-variant-numeric:tabular-nums}'
			+ 'small{display:block;color:#bdccd9;font-size:13px}b{font-size:30px;white-space:nowrap}';
		win.document.head.append(style);
		win.document.title = 'VSpin';
		mini.win = win;
		// Each frame is requested from both windows, the first one wins: a hidden tab gets no frames of its own.
		window.requestAnimationFrame = (callback) => {
			let done = false;
			const run = (time) => { if (!done) { done = true; callback(time); } };
			if (mini.win) mini.win.requestAnimationFrame(run);
			return nativeFrame(run);
		};
		win.addEventListener('pagehide', () => { mini.win = null; window.requestAnimationFrame = nativeFrame; });
		render();
	};
	window.vspinMini = mini;
})();
"""

var _since_s := UPDATE_S


static func supported() -> bool:
	return OS.has_feature("web") and bool(JavaScriptBridge.eval("'documentPictureInPicture' in window", true))


## `values`: phase, phase_left, total_left, target (training; "" without), time, distance, power, pulse, cadence,
## calories.
static func rows(values: Dictionary) -> Array:
	var result := []
	if str(values.get("phase", "")).is_empty():
		result.append(["Zeit", values.get("time", "")])
		result.append(["Strecke", values.get("distance", "")])
	else:
		result.append([values["phase"], values.get("phase_left", "")])
		result.append(["Gesamt noch", values.get("total_left", "")])
		result.append(["Ziel", values.get("target", "")])
	result.append(["Leistung", values.get("power", "")])
	result.append(["Puls", values.get("pulse", "")])
	result.append(["Kadenz", values.get("cadence", "")])
	result.append(["Kalorien", values.get("calories", "")])
	return result.map(func(row): return [row[0], row[1] if not str(row[1]).is_empty() else "--"])


func toggle() -> void:
	JavaScriptBridge.eval(SCRIPT, true)
	JavaScriptBridge.eval("window.vspinMini.toggle()", true)
	_since_s = UPDATE_S


func show_values(values: Dictionary, delta: float) -> void:
	_since_s += delta
	if _since_s < UPDATE_S:
		return
	_since_s = 0.0
	JavaScriptBridge.eval("window.vspinMini && window.vspinMini.update(%s)" % JSON.stringify(rows(values)), true)
