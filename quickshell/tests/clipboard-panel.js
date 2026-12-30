// Tests for what modules/clipboard/ClipboardManager.qml shows of the history
// as it's read and cleared: its functions, taken from the file itself and run
// with stand-ins for its processes.
//
//     node tests/clipboard-panel.js
const fs = require("fs"), path = require("path");
const read = f => fs.readFileSync(path.join(__dirname, "..", f), "utf8");
const QML = read("modules/clipboard/ClipboardManager.qml"), SERVICE = read("services/ClipboardHistory.qml");

let n = 0, bad = 0;
function is(name, got, want) {
    n++;
    const same = JSON.stringify(got) === JSON.stringify(want);
    if (!same)
        bad = 1;
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)));
}

// `function name(...) {...}` of the panel's, up to the brace at its indent.
function panelFn(name, scope) {
    const m = QML.match(new RegExp("\\n    function " + name + "(\\([^)]*\\) \\{\\n[\\s\\S]*?\\n    \\})"));
    return new Function("$", "with ($) { return (function" + m[1] + ") }")(scope);
}
function panel() {
    const proc = () => ({ starts: 0, _on: false, get running() { return this._on; }, set running(v) { if (v && !this._on) this.starts++; this._on = v; } });
    const r = { clipAllEntries: [], thumbs: {}, _thumbGen: 0, _stale: false, _clipBuf: "", _dragKey: "", _dragReady: false,
        _script: "SCRIPT", loadClipboard: proc(), thumbDecoder: proc(), console: { warn() { r.warned = true; } } };
    r.root = r;
    for (const f of ["reload", "_loaded", "_thumbed", "_wiped", "_fileUrl"])
        r[f] = panelFn(f, r);
    // cliphist's list ends
    r.listed = (text, code) => { r._clipBuf += text; r.loadClipboard._on = false; r._loaded(code || 0); };
    r.shown = () => r.clipAllEntries.map(e => e.clipId);
    return r;
}
const LIST = "7\t[[ binary data 2 KiB png 10x10 ]]\n6\thello\n5\t[[ binary data 9 KiB jpeg 90x90 ]]\n";

let r = panel();
r.reload(); r.listed(LIST);
is("the list, and previews of its images by id", [r.shown(), r.thumbDecoder.command, r.thumbDecoder.running], [["7", "6", "5"], ["SCRIPT", "thumbs", "7", "5"], true]);
r._thumbed(0, "7\t/run/user/1/a #b/thumb-7.png\n");
is("a preview's address, and none for the one not made", r.thumbs, { 7: "file:///run/user/1/a%20%23b/thumb-7.png" });
r._thumbed(3, "");
is("no private folder: no previews, the list stays", [r.thumbs, r.shown().length, r.warned], [{}, 3, true]);

r = panel(); r.reload(); r.listed(LIST); r._thumbed(0, "7\t/x/thumb-7.png\n"); r._dragKey = "7"; r._dragReady = true;
r._wiped(false);
is("clearing failed: everything stays on show, and it's read again", [r.shown(), Object.keys(r.thumbs), r.loadClipboard.starts], [["7", "6", "5"], ["7"], 2]);
r.listed("", 1);
is("which failing too doesn't empty it", r.shown(), ["7", "6", "5"]);
r._wiped(true);
is("cleared: the list, previews and what was ready to drag go", [r.shown(), r.thumbs, r._dragKey, r._dragReady], [[], {}, "", false]);

r = panel(); r.reload(); r._clipBuf = "7\told\n"; r._wiped(true); r.listed("6\told\n");
is("a list from before the clearing isn't shown, but read again", [r.shown(), r.loadClipboard.starts, r._clipBuf], [[], 2, ""]);
r.listed("8\tnew\n");
is("and what's been copied since is", r.shown(), ["8"]);

// The service's word on it, from the script's exit code.
const onExited = SERVICE.match(/id: wipeProcess[\s\S]*?onExited: \((.*?)\) => (.*)/);
const word = (code, status) => { let w; new Function("root", onExited[1], onExited[2])({ wiped: c => w = c }, code, status); return w; };
is("cleared only if the script says so", [word(0, 0), word(100, 0), word(1, 0), word(2, 0), word(9, 1), word(0, 1)], [true, true, false, false, false, false]);

console.log("\n" + n + " checks: " + (bad ? "FAILURES" : "all passed"));
process.exit(bad);
