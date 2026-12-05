.pragma library
// easybind view model: the only place that knows the data shape (contract easybind/1: `easybind read --json`,
// contract/fixture.json) and the write request easybind sends to `easybind validate/plan/apply`.
// Pure functions, no Quickshell, no I/O.

var SH = 1, CT = 4, AL = 8, CMD = 32, SU = 64

// The keyboard as drawn: [id, cap, width in units]. 14.6 units wide.
var ROWS = [
  [["esc", "esc", 1], ["f1", "F1", 1], ["f2", "F2", 1], ["f3", "F3", 1], ["f4", "F4", 1], ["f5", "F5", 1],
   ["f6", "F6", 1], ["f7", "F7", 1], ["f8", "F8", 1], ["f9", "F9", 1], ["f10", "F10", 1], ["f11", "F11", 1],
   ["f12", "F12", 1], ["del", "del", 1.6]],
  [["grave", "`", 1], ["1", "1", 1], ["2", "2", 1], ["3", "3", 1], ["4", "4", 1], ["5", "5", 1], ["6", "6", 1],
   ["7", "7", 1], ["8", "8", 1], ["9", "9", 1], ["0", "0", 1], ["minus", "-", 1], ["equal", "=", 1], ["bksp", "⌫", 1.6]],
  [["tab", "tab", 1.5], ["q", "Q", 1], ["w", "W", 1], ["e", "E", 1], ["r", "R", 1], ["t", "T", 1], ["y", "Y", 1],
   ["u", "U", 1], ["i", "I", 1], ["o", "O", 1], ["p", "P", 1], ["lbr", "[", 1], ["rbr", "]", 1], ["bsl", "\\", 1.1]],
  [["caps", "caps", 1.8], ["a", "A", 1], ["s", "S", 1], ["d", "D", 1], ["f", "F", 1], ["g", "G", 1], ["h", "H", 1],
   ["j", "J", 1], ["k", "K", 1], ["l", "L", 1], ["semi", ";", 1], ["quote", "'", 1], ["ret", "return", 1.8]],
  [["lshift", "shift", 2.3], ["z", "Z", 1], ["x", "X", 1], ["c", "C", 1], ["v", "V", 1], ["b", "B", 1], ["n", "N", 1],
   ["m", "M", 1], ["comma", ",", 1], ["period", ".", 1], ["slash", "/", 1], ["rshift", "shift", 2.3]],
  [["lctrl", "ctrl", 1.2], ["fn", "fn", 1], ["super", "win", 1.2], ["lalt", "alt", 1.2], ["space", "space", 4.0],
   ["ralt", "alt", 1], ["rctrl", "ctrl", 1], ["left", "←", 1], ["up", "↑", 1], ["down", "↓", 1], ["right", "→", 1]]
]
var BOARD_UNITS = 14.6

// Modifier keys light up with the layer; they and fn are never bindable targets.
// The layout assumption carried over: Caps is Super/Mod4, left Windows (id "super") is Command/Mod3.
var MODKEY = { caps: SU, "super": CMD, lshift: SH, rshift: SH, lctrl: CT, rctrl: CT, lalt: AL, ralt: AL }
var CAPS = {}
var KEYS = []          // drawn, bindable key ids (del included: drawn dark until bound)
;(function() {
  for (var r = 0; r < ROWS.length; r++) for (var c = 0; c < ROWS[r].length; c++) {
    var k = ROWS[r][c][0]
    CAPS[k] = ROWS[r][c][1]
    if (!(k in MODKEY) && k !== "fn") KEYS.push(k)
  }
})()

function isModKey(id) { return id in MODKEY }
function isStructural(id) { return id in MODKEY || id === "fn" }
// del sits dark in D's structure row; it only counts as free/bindable once something is on it.
function countsAsFree(id) { return KEYS.indexOf(id) >= 0 && id !== "del" }

// Hyprland key names and code:NN keycodes to the drawn key ids. Unknown keys stay off the map
// (XF86 media keys, mouse buttons, lid switches): they count in the tab, not on the board.
var NAMES = { BACKSPACE: "bksp", DELETE: "del", ESCAPE: "esc", RETURN: "ret", ENTER: "ret", SPACE: "space",
  TAB: "tab", PERIOD: "period", SLASH: "slash", COMMA: "comma", GRAVE: "grave", MINUS: "minus", EQUAL: "equal",
  SEMICOLON: "semi", APOSTROPHE: "quote", BRACKETLEFT: "lbr", BRACKETRIGHT: "rbr", BACKSLASH: "bsl",
  LEFT: "left", RIGHT: "right", UP: "up", DOWN: "down" }
var CODES = { 9: "esc", 10: "1", 11: "2", 12: "3", 13: "4", 14: "5", 15: "6", 16: "7", 17: "8", 18: "9", 19: "0",
  20: "minus", 21: "equal", 22: "bksp", 23: "tab", 34: "lbr", 35: "rbr", 36: "ret", 47: "semi", 48: "quote",
  49: "grave", 51: "bsl", 59: "comma", 60: "period", 61: "slash", 65: "space", 111: "up", 113: "left",
  114: "right", 116: "down", 119: "del",
  24: "q", 25: "w", 26: "e", 27: "r", 28: "t", 29: "y", 30: "u", 31: "i", 32: "o", 33: "p",
  38: "a", 39: "s", 40: "d", 41: "f", 42: "g", 43: "h", 44: "j", 45: "k", 46: "l",
  52: "z", 53: "x", 54: "c", 55: "v", 56: "b", 57: "n", 58: "m",
  67: "f1", 68: "f2", 69: "f3", 70: "f4", 71: "f5", 72: "f6", 73: "f7", 74: "f8", 75: "f9", 76: "f10",
  95: "f11", 96: "f12" }
var CODE_OF = {}
for (var code in CODES) CODE_OF[CODES[code]] = Number(code)

// The key a write names: keysyms for letters, F keys and named keys, code:NN for digits and
// punctuation (layout-independent, as Omarchy writes its workspace binds).
var HYPR_NAME = { esc: "ESCAPE", tab: "TAB", ret: "RETURN", space: "SPACE", bksp: "BACKSPACE", del: "DELETE",
  left: "LEFT", right: "RIGHT", up: "UP", down: "DOWN" }
function hyprKey(keyId) {
  if (HYPR_NAME[keyId]) return HYPR_NAME[keyId]
  if (/^[a-z]$/.test(keyId) || /^f\d+$/.test(keyId)) return keyId.toUpperCase()
  return CODE_OF[keyId] ? "code:" + CODE_OF[keyId] : ""
}

function keyIdFor(raw) {
  var k = String(raw || "")
  var m = /^code:(\d+)$/.exec(k)
  if (m) return CODES[Number(m[1])] || ""
  var up = k.toUpperCase()
  if (NAMES[up]) return NAMES[up]
  if (/^[A-Z0-9]$/.test(up)) return up.toLowerCase()
  if (/^F([1-9]|1[0-2])$/.test(up)) return up.toLowerCase()
  return ""
}

// ---- Labels

var EXACT = { "Clipboard history": "Clips", "File manager": "Files", "Passwords": "Passwd", "Terminal": "Term",
  "www.youtube.com": "YouTube", "x.com": "X", "Screenrecording": "Record", "Next track": "Next",
  "Play or pause": "Play", "Previous track": "Prev", "Minimize window to the dock": "Hide", "Select all": "Sel all",
  "Universal copy": "Copy", "Universal paste": "Paste", "Universal cut": "Cut", "Universal undo": "Undo", "Switch input language": "Lang",
  "Toggle window split": "Split", "Pseudo window": "Pseudo", "Pop window out (float & pin)": "Pop out",
  "Restore window width": "Width", "Cycle workspace layout": "Layout", "Toggle scratchpad": "Scratch",
  "Toggle Quake console": "Quake", "Next workspace": "Next WS", "Previous workspace": "Prev WS",
  "Toggle window grouping": "Group", "System menu": "System", "Keybindings": "Keys", "Toggle top bar": "Bar",
  "Calculator": "Calc", "Clipboard manager": "Clips", "Capture menu": "Capture", "Theme menu": "Theme",
  "Background switcher": "Wallpap", "Omarchy menu": "Omarchy menu", "Bluetooth": "BT", "Network": "Net",
  "Calendar": "Cal", "Obsidian": "Obsid.", "Set reminder": "Remind", "Dismiss last notification": "Dismiss" }
var RULES = [[/^Switch to workspace (\d+)$/i, "WS $1"], [/^Move window silently to workspace (\d+)$/i, "Send $1"],
  [/^Move window to workspace (\d+)$/i, "Move $1"], [/^Former workspace$/, "Last"], [/^Swap window.*$/, "Swap"],
  [/^(Focus|Move focus).*$/, "Focus"],
  [/^Move window to group.*$/, "Group"], [/^Screenshot an area$/, "Area"], [/^Screenshot a window$/, "Window"],
  [/^Screenshot the screen$/, "Screen"], [/^Brightness down$/, "Dim"], [/^Brightness up$/, "Bright"],
  [/^Volume down$/i, "Vol −"], [/^Volume up$/i, "Vol +"], [/^Extract text.*$/, "OCR"], [/^OCR.*$/, "OCR"],
  [/^Toggle window gaps$/i, "Gaps"], [/^Full screen$/, "Full"], [/^Grow window$/, "Grow"],
  [/^Shrink window.*$/, "Shrink"], [/^Expand window.*$/, "Expand"], [/^Move window to monitor left$/, "◂ Mon"],
  [/^Toggle window floating.*$/, "Float"], [/^Minimi[sz]e window.*$/, "Hide"], [/^Close window$/i, "Close"],
  [/^Lock system$/i, "Lock"], [/^Screen ?recording.*$/i, "Record"], [/^Scratchpad terminal$/, "Scratch"],
  [/^github\.com$/, "GitHub"], [/^Bar panel (\d)$/, "Panel $1"], [/^Switch to group window (\d)$/, "Tab $1"],
  [/^Emojis?$/, "Emojis"]]

// What a bind is called on its key and in the panel: its own description (the catalog name is the
// action's), without the "Command: " prefix the read-only Command binds carry.
function bindName(bind) {
  if (!bind) return ""
  return String(bind.description || (bind.action ? bind.action.name : "")).replace(/^Command: /, "")
}

function shortLabel(name) {
  var s = String(name || "")
  if (EXACT[s]) return EXACT[s]
  for (var i = 0; i < RULES.length; i++) if (RULES[i][0].test(s)) return s.replace(RULES[i][0], RULES[i][1])
  s = s.replace(/^(Toggle|Open|Launch|Show) /, "")
  return s.split(" ")[0].slice(0, 8)
}

// ---- Modifiers: one table for every name, symbol and chip. Super (Caps) carries the accent, as Hyper
// did in D; Command is left Windows (Mod3).

var MODS = [
  { bit: SU, name: "Super", sym: "", base: true, accent: true },
  { bit: CMD, name: "Command", sym: "", base: true, accent: false },
  { bit: SH, name: "Shift", sym: "⇧", base: false, accent: false },
  { bit: CT, name: "Ctrl", sym: "⌃", base: false, accent: false },
  { bit: AL, name: "Alt", sym: "⌥", base: false, accent: false }
]
function modsOf(modmask) {
  var out = []
  for (var i = 0; i < MODS.length; i++) {
    var m = MODS[i]
    if ((modmask & m.bit) && !(m.base && out.length)) out.push(m)
  }
  return out
}
function baseMod(modmask) {
  var m = modsOf(modmask)[0]
  return m && m.base ? m : null
}
function familyOf(modmask) {
  var b = baseMod(modmask)
  return b ? b.name.toLowerCase() : "plain"
}
function extraSym(modmask) {
  return modsOf(modmask).map(function(m) { return m.sym }).join("")
}
function layerName(modmask) {
  var p = modsOf(modmask).map(function(m) { return m.name })
  return p.length ? p.join(" + ") : "No modifier"
}
// Tab text: the family name on its base layer, the extra modifiers' symbols on the rest.
function tabLabel(modmask, familyName) { return extraSym(modmask) || familyName }
// "Super ⇧ A": where else an action already sits.
function chordText(modmask, keyId) {
  var b = baseMod(modmask)
  return [b ? b.name : "", extraSym(modmask), CAPS[keyId] || keyId].filter(function(x) { return x }).join(" ")
}
// Chips for the panel header: [{text, accent}]. cap overrides the key's text (off-board keys).
function chordParts(modmask, keyId, cap) {
  return modsOf(modmask).map(function(m) { return { text: m.name, accent: m.accent } })
    .concat([{ text: cap || CAPS[keyId] || keyId, accent: false }])
}
// What a modifier key shows when nothing is on it: caps "Super", left Windows "Command".
function restingLabel(keyId) {
  var b = MODKEY[keyId] ? baseMod(MODKEY[keyId]) : null
  return b ? b.name : ""
}

// ---- Normalize

function normalize(data) {
  data = data || {}
  var groups = {}, groupList = data.groups || []
  for (var g = 0; g < groupList.length; g++) groups[groupList[g].id] = groupList[g]
  var byLayer = {}, byAction = {}, count = {}, shared = {}, others = {}
  var binds = data.binds || []
  // Submap binds sit on no layer: kept aside and counted, so the total matches hyprctl.
  var submapBinds = binds.filter(function(b) { return !!b.submap })
  binds = binds.filter(function(b) { return !b.submap })
  for (var i = 0; i < binds.length; i++) {
    var b = binds[i]
    count[b.modmask] = (count[b.modmask] || 0) + 1
    // Off-board binds (XF86 keys, Print, mouse, lid switches, the Caps tap) have no key to sit on:
    // they are listed under the board as their layer's other keys.
    var kid = b.mouse ? "" : keyIdFor(b.key)
    if (!kid) {
      (others[b.modmask] = others[b.modmask] || []).push(b)
      continue
    }
    if (!byLayer[b.modmask]) byLayer[b.modmask] = {}
    // Two binds on one chord (|9|TAB and |9|TAB|2): the key shows the last; both are kept for the reason.
    if (byLayer[b.modmask][kid]) {
      var both = b.modmask + "|" + kid
      shared[both] = (shared[both] || [byLayer[b.modmask][kid]]).concat([b])
    }
    byLayer[b.modmask][kid] = b
    var aid = b.action ? b.action.id : ""
    ;(byAction[aid] = byAction[aid] || []).push({ modmask: b.modmask, keyId: kid })
  }
  // Every agreed action (the custom entry is the "Run …" row, not a result), then any bound action the
  // catalog lacks, so search finds what is bound.
  var actions = [], seen = {}, hay = {}
  var src = data.actions || []
  for (var a = 0; a < src.length; a++) {
    if (src[a].source === "custom") continue
    actions.push(src[a]); seen[src[a].id] = true
  }
  for (var j = 0; j < binds.length; j++) {
    var act = binds[j].action || {}
    // Sent as your own command, so only a bound action with a shell command can go elsewhere.
    if (!seen[act.id] && act.command) {
      seen[act.id] = true
      actions.push({ id: act.id, name: bindName(binds[j]), group: binds[j].group, source: "bound",
        command: act.command })
    }
  }
  for (var h = 0; h < actions.length; h++)
    hay[actions[h].id] = (String(actions[h].name) + " " + String(actions[h].command || "")).toLowerCase()
  var readOnlyMasks = {}, editableNames = []
  var families = (data.families || []).map(function(f) {
    if (f.readOnly) for (var r = 0; r < (f.layers || []).length; r++) readOnlyMasks[f.layers[r].modmask] = true
    else editableNames.push(f.name)
    var layers = (f.layers || []).map(function(l) { return { modmask: l.modmask, count: count[l.modmask] || 0 } })
    layers.sort(function(x, y) { return layerRank(x.modmask) - layerRank(y.modmask) })
    return { id: f.id, name: f.name, layers: layers }
  })
  // Submap binds join their modmask's other keys too, so every bind is visible somewhere.
  for (var sb = 0; sb < submapBinds.length; sb++)
    (others[submapBinds[sb].modmask] = others[submapBinds[sb].modmask] || []).push(submapBinds[sb])
  return { total: binds.length + submapBinds.length, submapBinds: submapBinds, others: others,
    families: families, byLayer: byLayer, byAction: byAction, shared: shared, groups: groups, groupList: groupList,
    actions: actions, hay: hay, binds: binds, readOnlyMasks: readOnlyMasks, editableNames: editableNames,
    captureProven: data.captureProven === true, opener: data.opener || null,
    error: data.error ? String(data.error) : "" }
}

// D's tab order inside a family: base, ⇧, ⌃, ⌥, ⇧⌥, ⌃⌥, ⇧⌃, ⇧⌃⌥; any other modmask after them.
var LAYER_ORDER = [0, SH, CT, AL, SH | AL, CT | AL, SH | CT, SH | CT | AL]
function layerRank(modmask) {
  var r = LAYER_ORDER.indexOf(modmask & (SH | CT | AL))
  return r < 0 ? 100 + modmask : r
}

// The opener hint: its chord when free, else what holds it.
function openerHint(model) {
  var o = model.opener || { modmask: SU, key: "SLASH", free: true }
  var keys = chordParts(o.modmask, keyIdFor(o.key)).map(function(p) { return p.text })
  // Once installed, the bind on the opener is easybind's own launcher: that is the opener, not a conflict.
  var mine = (o.conflict || []).every(function(c) {
    var b = model.binds.filter(function(x) { return x.id === c.id })[0]
    return b && /easybind-open/.test(String(b.action && b.action.command || ""))
  })
  if (o.free || mine) return { keys: keys, text: "" }
  return { keys: [], text: keys.join(" + ") + " is taken by " + (o.conflict || []).map(function(c) { return c.description }).join(", ") }
}

// easybind writes only where the data allows it: a read-only family (Plain, Command) or a bind whose
// source is not editable is shown, never offered for edit, unbind or record. "" means editable.
function readOnlyReason(model, modmask, bind) {
  if (model.readOnlyMasks[modmask]) return "Read-only: easybind edits " + model.editableNames.join(", ") + " binds only."
  if (bind && bind.source && bind.source.editable === false)
    return "Read-only: " + (bind.source.readOnlyReason || "easybind does not write this bind's file.")
  // The opener runs easybind itself: unbinding or moving it from its own panel would strand easybind.
  if (bind && /easybind-open/.test(String(bind.action && bind.action.command || "")))
    return "Read-only: this is easybind's own opener."
  // easybind edits by chord, so an unbind here would remove every bind on it.
  var kid = bind ? keyIdFor(bind.key) : ""
  var many = bind ? model.shared[modmask + "|" + kid] : null
  if (many) return many.length + " binds share " + chordText(modmask, kid) + ": " +
    many.map(bindName).join(", ") + ". Edit them in bindings.lua."
  return shadowNote(bind)
}

// keyId is a board key, or "other:<n>" for the layer's n-th off-board bind.
function bindAt(model, modmask, keyId) {
  var m = /^other:(\d+)$/.exec(keyId)
  if (m) return (model.others[modmask] || [])[Number(m[1])] || null
  var l = model.byLayer[modmask]
  return l ? (l[keyId] || null) : null
}
function isOther(keyId) { return /^other:/.test(keyId) }
// A chip's label: the short name, or a dash for binds with none (lid switches, submap keys).
function otherLabel(bind) {
  var n = bindName(bind)
  return !n || /^\(no /.test(n) ? "—" : shortLabel(n)
}

// An off-board bind's key, readably: XF86AudioMute → AudioMute, switch:on:Lid Switch → Lid Switch on.
function otherKeyName(bind) {
  var k = String(bind.key || "")
  var sw = /^switch:(on|off):(.*)$/.exec(k)
  if (sw) return sw[2].replace(/ (power\/lid events|Switch)$/, "") + " " + sw[1]
  var code = /^code:(\d+)$/.exec(k)
  if (code) return (code[1] === "66" ? "Caps" : "code " + code[1])
  if (/^mouse:(\d+)$/.test(k)) return "Mouse " + k.slice(6)
  k = k.replace(/^XF86/, "")
  if (k === "PRINT") k = "Print"
  // A submap bind is not part of the layer's tab count: say where it lives.
  return bind.submap ? k + " · " + bind.submap + " submap" : k
}

function groupColor(model, id, fallback) {
  var g = model.groups[id]
  return g ? g.color : fallback
}
function groupName(model, id) {
  var g = model.groups[id]
  return g ? g.name : ""
}

// Legend: this layer's binds per group, board and other keys alike, then free board keys.
function legend(model, modmask) {
  var l = model.byLayer[modmask] || {}, n = {}, free = 0
  for (var k in l) n[l[k].group] = (n[l[k].group] || 0) + 1
  var o = model.others[modmask] || []
  for (var j = 0; j < o.length; j++) n[o[j].group] = (n[o[j].group] || 0) + 1
  for (var i = 0; i < KEYS.length; i++) if (countsAsFree(KEYS[i]) && !l[KEYS[i]]) free++
  var out = model.groupList.map(function(g) { return { name: g.name, color: g.color, count: n[g.id] || 0, free: false } })
  out.push({ name: "Free", color: "transparent", count: free, free: true })
  return out
}

// ---- Search

var SOURCE_LABEL = { omarchy: "Omarchy", app: "App", custom: "Command" }

// "on Super ⇧ A" for an action already on the board, same family first; else its source.
function rowFor(model, action, family) {
  var places = model.byAction[action.id] || [], where = ""
  for (var i = 0; i < places.length; i++) {
    var t = "on " + chordText(places[i].modmask, places[i].keyId)
    if (familyOf(places[i].modmask) === family) { where = t; break }
    if (!where) where = t
  }
  return { kind: "action", action: action, name: action.name, group: action.group,
    color: groupColor(model, action.group, ""), detail: where || SOURCE_LABEL[action.source] || "" }
}

// Empty query: same-group actions not already on this layer (D shows "Screenshot a window · on Hyper ⇧ A"
// under Hyper S). Typed query: substring match over every action, then "Your own command".
function search(model, query, modmask, keyId, limit) {
  var family = familyOf(modmask)
  var here = bindAt(model, modmask, keyId)
  var layer = model.byLayer[modmask] || {}
  var onLayer = {}
  for (var k in layer) if (layer[k].action) onLayer[layer[k].action.id] = true
  var q = String(query || "").trim().toLowerCase()
  var rows = []
  if (!q) {
    var group = here ? here.group : ""
    var picked = model.actions.filter(function(a) {
      return (!group || a.group === group) && !onLayer[a.id]
    })
    // A bound key offers actions already in use elsewhere first; a free key offers unused ones first.
    picked.sort(function(x, y) {
      var px = model.byAction[x.id] ? 0 : 1, py = model.byAction[y.id] ? 0 : 1
      return here ? px - py : py - px
    })
    rows = picked.slice(0, limit).map(function(a) { return rowFor(model, a, family) })
  } else {
    var words = q.split(/\s+/)
    var hits = model.actions.filter(function(a) {
      for (var w = 0; w < words.length; w++) if (model.hay[a.id].indexOf(words[w]) < 0) return false
      return !(here && here.action && here.action.id === a.id)
    })
    hits.sort(function(x, y) {
      var sx = String(x.name).toLowerCase().indexOf(q) === 0 ? 0 : 1
      var sy = String(y.name).toLowerCase().indexOf(q) === 0 ? 0 : 1
      return sx - sy || String(x.name).localeCompare(String(y.name))
    })
    rows = hits.slice(0, limit - 1).map(function(a) { return rowFor(model, a, family) })
    rows.push({ kind: "command", action: { id: "custom", name: query.trim(), command: query.trim(), source: "custom" },
      name: "Run “" + query.trim() + "”", group: "", detail: "Your own command" })
  }
  return rows
}

// ---- Board geometry and cursor

// Keys with their x (in units) per row, for drawing and arrow navigation.
function rowKeys(r) {
  var x = 0, out = []
  for (var c = 0; c < ROWS[r].length; c++) {
    var w = ROWS[r][c][2]
    out.push({ id: ROWS[r][c][0], cap: ROWS[r][c][1], x: x, w: w })
    x += w
  }
  return out
}

function locate(keyId) {
  for (var r = 0; r < ROWS.length; r++) for (var c = 0; c < ROWS[r].length; c++)
    if (ROWS[r][c][0] === keyId) return { row: r, col: c }
  return { row: 0, col: 0 }
}

// Arrow movement skips modifiers and fn: the cursor only lands where a bind can go.
function step(keyId, dx, dy) {
  var p = locate(keyId)
  var keys = rowKeys(p.row)
  if (dx) {
    var c = p.col
    do { c += dx } while (c >= 0 && c < keys.length && isStructural(keys[c].id))
    return c >= 0 && c < keys.length ? keys[c].id : keyId
  }
  var cur = keys[p.col], mid = cur.x + cur.w / 2
  for (var r = p.row + dy; r >= 0 && r < ROWS.length; r += dy) {
    var best = null, dist = 1e9, row = rowKeys(r)
    for (var i = 0; i < row.length; i++) {
      if (isStructural(row[i].id)) continue
      var d = Math.abs(row[i].x + row[i].w / 2 - mid)
      if (d < dist) { dist = d; best = row[i].id }
    }
    if (best) return best
  }
  return keyId
}

// ---- Recording

// Qt key and modifier values (a .pragma library has no Qt enums in scope at load).
var K = { Shift: 0x01000020, Control: 0x01000021, Meta: 0x01000022, Alt: 0x01000023, CapsLock: 0x01000024,
  F1: 0x01000030, Super_L: 0x01000053, Super_R: 0x01000054, Hyper_L: 0x01000056, Hyper_R: 0x01000057,
  AltGr: 0x01001103, Mode_switch: 0x0100117e, unknown: 0x01ffffff }
var M = { Shift: 0x02000000, Control: 0x04000000, Alt: 0x08000000, Meta: 0x10000000, GroupSwitch: 0x40000000 }
var LEFT_WIN_CODE = 133   // xkb keycode of left Windows: Level5 under lv5:lwin_switch_lock, Mod3 in Hyprland

// A bare modifier (a Caps tap too) never records a chord.
var BARE = [K.Shift, K.Control, K.Meta, K.Alt, K.CapsLock, K.Super_L, K.Super_R, K.Hyper_L, K.Hyper_R, K.AltGr,
  K.Mode_switch]
function isBareModifier(key) { return BARE.indexOf(key) >= 0 }
// Left Windows has no Qt key or modifier: it arrives as an unknown key, by its keycode, or as GroupSwitch.
function isCommandKey(key, scancode) { return key === K.unknown || key === 0 || scancode === LEFT_WIN_CODE }

var QT_KEYS = { 0x01000000: "esc", 0x01000001: "tab", 0x01000003: "bksp", 0x01000004: "ret", 0x01000005: "ret",
  0x01000007: "del", 0x01000012: "left", 0x01000013: "up", 0x01000014: "right", 0x01000015: "down", 0x20: "space",
  0x2c: "comma", 0x2e: "period", 0x2f: "slash", 0x2d: "minus", 0x3d: "equal", 0x3b: "semi", 0x27: "quote",
  0x5b: "lbr", 0x5d: "rbr", 0x5c: "bsl", 0x60: "grave" }
// The board key of a key event: by xkb keycode when the platform gives one (layout and Shift proof),
// else by Qt key (synthetic events carry keycode 0).
function keyIdFromEvent(key, scancode) {
  if (CODES[scancode]) return CODES[scancode]
  if (key >= 0x41 && key <= 0x5a) return String.fromCharCode(key + 32)
  if (key >= 0x30 && key <= 0x39) return String.fromCharCode(key)
  if (key >= K.F1 && key < K.F1 + 12) return "f" + (key - K.F1 + 1)
  return QT_KEYS[key] || ""
}
function modmaskFrom(modifiers, command) {
  return (modifiers & M.Meta ? SU : 0) | (modifiers & M.Shift ? SH : 0) | (modifiers & M.Control ? CT : 0) |
    (modifiers & M.Alt ? AL : 0) | (command || (modifiers & M.GroupSwitch) ? CMD : 0)
}

// ---- Writes

// Why a bind may not go to modmask+keyId (create, move, record); "" when it may.
function targetRefusal(model, modmask, keyId, bind) {
  if (!keyId) return "That key is not on the board."
  if (modmask & CMD) return "Command (left Windows) shortcuts are read-only. Record with Caps (Super)."
  if (model.readOnlyMasks[modmask]) return readOnlyReason(model, modmask, null)
  var o = model.opener
  if (o && modmask === o.modmask && keyId === keyIdFor(o.key)) return chordText(modmask, keyId) + " opens easybind."
  // A bare or Shift-only printable key would swallow typing everywhere, easybind's own search included.
  if ((modmask & ~SH) === 0 && !/^f\d+$/.test(keyId))
    return chordText(modmask, keyId) + " would swallow typing everywhere. Add Super, Ctrl or Alt, or use an F key."
  var at = bindAt(model, modmask, keyId)
  if (at && bind && at.id === bind.id) return "That is already its shortcut."
  if (at) return chordText(modmask, keyId) + " is taken by " + bindName(at) + "."
  return ""
}

// Hyprland's chord order, as the contract writes it: SUPER + CTRL + ALT + SHIFT + key.
var CHORD_ORDER = [[SU, "SUPER"], [CMD, "MOD3"], [CT, "CTRL"], [AL, "ALT"], [SH, "SHIFT"]]
function hyprChord(modmask, keyId) {
  var p = CHORD_ORDER.filter(function(m) { return modmask & m[0] }).map(function(m) { return m[1] })
  return p.concat([hyprKey(keyId)]).join(" + ")
}

// The write ops easybind sends to `easybind plan` and `easybind apply` (on stdin, as the CLI's `--op` JSON):
//   replace  {op: "set", chord, action, command?, description, replaces: <bind id>}
//   create   {op: "set", chord, action, command?, description}
//   unbind   {op: "unbind", chord}
//   move     {op: "move", from: <chord>, to: <chord>}
// `action` is a catalog/app id, or "custom" with the command (your own command, and bound actions the
// catalog lacks). A recorded chord goes through `easybind validate --chord C --replaces ID` first.
function writeRequest(op, bind, modmask, keyId, action) {
  var to = keyId ? hyprChord(modmask, keyId) : ""
  if (op === "unbind") return { op: "unbind", chord: bind.chord }
  if (op === "move") return { op: "move", from: bind.chord, to: to }
  var r = { op: "set", chord: op === "replace" ? bind.chord : to }
  var catalog = action.source && action.source !== "custom" && action.source !== "bound"
  r.action = catalog ? action.id : "custom"
  if (!catalog) r.command = action.command || ""
  r.description = action.name
  if (op === "replace") r.replaces = bind.id
  return r
}

// Shadowed: the declaring file loads after bindings.lua, so a change saved there would be replaced on
// reload; easybind refuses it, so it offers none.
function shadowNote(bind) {
  if (!bind || !bind.source || !bind.source.editShadowed) return ""
  var f = String(bind.source.file || "its file").replace(/^.*\//, "")
  return f + " loads after bindings.lua: a change saved here would be replaced on reload."
}
