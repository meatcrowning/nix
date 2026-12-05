import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Dialogs
import "../../qmlcommon"

// Painter's whole surface, as an ITEM rather than a Window — because it has two
// roofs, and only one of them is a QML window (docs/DESIGN.md §7.6):
//
//   Hyprland session:  Main.qml wraps this in a `Window`; chrome is the hyprvtb
//                      titlebar column (the Titlebar block at the bottom).
//   Plasma session:    main.py hosts this file directly in a `QQuickWidget`
//                      inside a real `QMainWindow` (`pylib/kdeshell.py`), so the
//                      menubar, toolbar and statusbar are genuine KDE widgets
//                      painted by the system style, and the styled window
//                      background shows through behind everything here that does
//                      not paint itself.
//
// Two panes: the controls on the left, results on the right.
Item {
    NativeContentContext {}
    id: root
    objectName: "painterRoot"

    // The desktop's one slide duration + curve (docs/DESIGN.md 6.2).
    Motion { id: motion }

    // In a Plasma session, the KDE style's own window background, drawn behind
    // everything here so this content sits on the same surface the menubar and
    // toolbar do. Invisible and inert in the Hyprland session.
    StyledBackground { anchors.fill: parent }

    property int view: 0            // 0 = params, 1 = gallery
    // THE PARAMETER COLUMN IS A TOOL VIEW: it can be put away. F7 hides it and
    // gives the whole window to the results — Okular's key for the same thing —
    // and it is remembered. It is NOT a dock: it was one for a day and a dock
    // is a second QQuickWidget, i.e. a second scene graph rendered on the GUI
    // thread every frame (apps/painter/main.py records his verdict).
    property bool showParams: true

    // BROWSE OR VIEW — Gwenview's spine, and the one piece of this that is not
    // chrome: the grid answers "what have I made", View answers "what does THIS
    // one look like", which no thumbnail can. Return or a double-click enters,
    // Escape leaves, and the walk keys move the SELECTION, which is what View
    // is showing — so there is one cursor, not two that can disagree.
    property bool inView: false
    readonly property bool selIsVideo: root.selOne !== ""
        && Gallery.isVideoAt(Gallery.indexOf(root.selOne))
    readonly property bool canZoom: root.inView && !root.selIsVideo
    // The before/after slider in View and Browse preview. On by default, and off
    // is per-session-remembered like the other view toggles.
    property bool showCompare: true
    // HOW MANY COLUMNS THE GRID LAYS OUT: 0 is automatic (whole columns of a
    // cell near 210px, the width-driven default), 1..6 a fixed count. See the
    // `cols*` rows in `actions` and `GalleryView.columns`.
    property int gridColumns: 0
    readonly property bool canCompare: root.inView
        ? (!root.selIsVideo && root.selOne !== "" && (App.compareRevision, App.compareSource(root.selOne)) !== "")
        : results.preview.canCompare
    readonly property bool canStep: Gallery.count > 1

    function enterView(path) {
        var p = path || root.selOne
        if (p === "" && Gallery.count > 0) p = Gallery.pathAt(0)
        if (p === "") return
        results.gallery.selectSingle(p)
        root.inView = true
    }

    // Walk the gallery, clamped rather than wrapped: an end you can fall off is
    // how you lose your place in a list of sixty.
    function stepOutput(d) {
        if (Gallery.count === 0) return
        var i = root.selOne === "" ? -1 : Gallery.indexOf(root.selOne)
        var n = i < 0 ? 0 : Math.max(0, Math.min(Gallery.count - 1, i + d))
        results.gallery.selectSingle(Gallery.pathAt(n))
    }
    property bool independentWildcards: false
    property bool showSettings: false
    // The preview viewport above the history — off by default, remembered.
    property bool showPreview: false

    // THE OUTPUT PANE IS NOT A LUXURY OF WIDE WINDOWS. Both panes used to vanish
    // below 900px unless they were the selected view, so in the parameters view
    // on a narrower window the results pane was simply not there — resize the
    // window and your images disappeared, with nothing saying why. The split now
    // holds at every width: the controls take their share, the gallery takes the
    // rest and adapts its own cell size (GalleryView), down to a single column.
    // Only below `splitFloor`, where neither pane could be read, does it fall
    // back to one-at-a-time on the p/g buttons (docs/DESIGN.md §5.6).
    readonly property int splitFloor: 560
    readonly property bool split: root.showParams && root.width >= root.splitFloor

    // ...and WHERE the divider sits is yours, dragged and remembered. The
    // clamps are the same two minimums as before, so the handle cannot starve
    // either side: the controls stop reading below ~300px and the gallery below
    // ~200px. Same shape as filer's splitter.
    // Keep the stored ratio as the results share, independent of pane order.
    // Moving the controls left must preserve their remembered width.
    readonly property real splitDefault: 0.58
    property real splitRatio: splitDefault
    readonly property int splitterW: 4
    readonly property int minLead: 200      // results
    readonly property int minTrail: 300     // controls
    readonly property int paneLeadW: Math.max(minLead,
        Math.min(root.width - splitterW - minTrail,
                 Math.round((root.width - splitterW) * splitRatio)))

    // Chrome greys to the SAME tone the hyprvtb titlebar fades to when the
    // window loses focus, so painter reads as inactive in lock-step with its
    // own titlebar instead of staying brighter than the bar beside it — the
    // idiom filer uses (docs/DESIGN.md §3.1). Body text and values keep their own
    // colours; only the accented chrome follows.
    // §3.1.1's app-side fade is RETIRED — his board call, 2026-08-09: with
    // "dim unfocused" on, the native decoration:dim_inactive scrim is the ONE
    // dimming mechanism, and an app that also greys its own foreground reads
    // darker than a plain window. The window always renders its focused tones;
    // the compositor dims the whole surface. Re-arm by restoring `root.active`
    // here — the plumbing is all still wired.
    readonly property bool winActive: true
    readonly property color fgAccent: winActive ? Theme.accent : Theme.inactive

    // Live generation settings, seeded from the selected model's family.
    readonly property var defaultSamplingPatch: ({
        shift_start: 3.5, shift_end: 1.2, start_percent: 0.0,
        end_percent: 0.5, curve: "ease_in", outside_window: "hold",
        multiplier: 1.0
    })

    property var gen: ({
        positive: "", negative: "", moss_layout: ({}),
        slg_single_layers: "22", slg_start_percent: 0.0, slg_end_percent: 1.0, moss_turbo_strength: 1.0,
        system_prompt: "", krea_sampling: "native", krea_shift: 1.15,
        reference_fit: "normal", reference_positive: true, reference_negative: true, reference_megapixels: 0.25, reference_phase: "early", reference_start: 0, reference_end: 1/3, useReferences: false,
        steps: 20, cfg: 1.0, denoise: 1.0,
        sampler_name: "euler", scheduler: "simple",
        seed: -1, randomSeed: true, reuseSeed: false, batch_size: 1, count: 1,
        // The aspect is two integers the user types; `aspect` is the "w:h"
        // string they compose, which is what App.dims (registry.calc_dims)
        // parses. Width and height are DERIVED — never set by hand, so there is
        // one source of truth for the size and the header badge cannot disagree
        // with the graph.
        aspectW: 1, aspectH: 1, megapixels: 1.0, multiple: 64,
        width: 1024, height: 1024,
        // Video only (a `kind: video` family). `useInputImage` is the mode
        // switch: on, the dropped image is the first frame AND the thing that
        // decides the aspect, so only MP is left to choose; off, it is plain
        // text-to-video with painter's usual aspect + MP. The image itself is a
        // file path and lives on App, not in here.
        duration: 5.0, fps: 24.0, useInputImage: false, useLastFrame: false,
        // `still` asks the video family for one frame instead of a clip
        // (registry._build_still): no time, no frames, aspect + MP is back.
        still: false,
        // Edit only. The output size is the dropped image's, scaled: `editNoScale`
        // keeps its exact width and height, otherwise `editMegapixels` is the
        // pixel budget the image is scaled to (its aspect kept), the same MP
        // control the video path offers. See EditScalePanel.qml and
        // registry._build_edit.
        editNoScale: true, editMegapixels: 1.5,
        negpip: false, modelSampling: false,
        ms: clone(defaultSamplingPatch),
        promptTransform: "none"
    })

    // MUTATING `gen` IN PLACE DOES NOTHING TO THE SCREEN. Every panel used to do
    // `var g = root.gen; g.x = v; root.gen = g` — and assigning a `property var`
    // the object it already holds emits NO change signal, so not one binding
    // re-evaluated. Measured, not guessed: the same edit through a fresh object
    // updates, through the same object does not. The values still reached
    // submit() (it reads `gen` at click time), which is why this looked like it
    // worked: what was broken was everything DISPLAYED from gen — the resolution
    // badge, the "= WxH" readout, a Spin showing a family's default, the seed box
    // grey-out, and the whole ModelSampling parameter block, which is bound to
    // `root.gen.modelSampling` and so never appeared when the toggle was flipped.
    //
    // So there is one way to change a setting, and it hands out a NEW object.
    function clone(o) {
        var c = {}
        for (var k in o) c[k] = o[k]
        return c
    }

    // set("steps", 30) — the only way a panel should write a setting.
    function set(key, value) {
        var g = clone(gen)
        g[key] = value
        if (key === "positive" && App.layoutSupport) {
            var imported = App.importLayoutPrompt(g)
            if (imported.positive !== value) {
                g = imported
                restoreSize(g, imported.moss_layout)
            }
        }
        gen = g
    }

    // The local agent bridge validates the patch before calling this. Replace
    // objects just as the visible controls do, preserving unrelated settings.
    function agentApply(patch) {
        var g = clone(gen)
        for (var key in patch) {
            if (key === "ms") {
                g.ms = clone(gen.ms)
                for (var mk in patch.ms) g.ms[mk] = patch.ms[mk]
            } else g[key] = patch[key]
        }
        if (patch.positive !== undefined && App.layoutSupport) {
            var imported = App.importLayoutPrompt(g)
            if (imported.positive !== g.positive) {
                g = imported
                restoreSize(g, imported.moss_layout)
            }
        }
        gen = g
        materializeSeedPolicy()
        recomputeDims()
    }

    // ...and the same for the nested ModelSampling block, which needs both
    // levels copied or the inner object is shared with the old one.
    // One replacement for a coupled change (e.g. a recipe switch).
    function setMany(patch) {
        gen = Object.assign(clone(gen), patch)
    }

    function setMs(key, value) {
        var g = clone(gen)
        g.ms = clone(gen.ms)
        g.ms[key] = value
        gen = g
    }

    // The old checkbox UI stored its policy beside a positive seed, which can
    // otherwise make the visible box disagree with what will be queued. Turn
    // that legacy state into the new explicit representation: -1 for random,
    // or the actual last seed as a fixed number. MOSS exposes reuse explicitly.
    function materializeSeedPolicy() {
        var g = clone(gen)
        if (App.layoutSupport && g.reuseSeed) {
            g.randomSeed = false
            if (App.lastSeed >= 0) g.seed = App.lastSeed
            gen = g
            return
        }
        if (g.reuseSeed && App.lastSeed >= 0) {
            g.seed = App.lastSeed
            g.randomSeed = false
        } else if (g.randomSeed || g.seed < 0) {
            g.seed = -1
            g.randomSeed = true
        } else {
            g.randomSeed = false
        }
        g.reuseSeed = false
        gen = g
    }

    // "3:2" -> [3, 2], and anything unparseable -> 1:1 rather than a NaN that
    // would propagate into the size and out into the graph.
    function parseAspect(s) {
        var m = String(s || "").split(":")
        var w = Math.round(parseFloat(m[0]))
        var h = Math.round(parseFloat(m[1]))
        if (!(w > 0) || !(h > 0)) return [1, 1]
        return [w, h]
    }

    // Which model's defaults `gen` currently reflects. A restored session sets
    // it to the model that was selected when it was saved, so the selection that
    // happens at startup does not immediately overwrite everything remembered.
    property string defaultsFor: ""

    // EACH PRESET KEEPS ITS OWN SETTINGS. The whole `gen` is remembered per
    // model name, so switching AWAY to another preset and back restores exactly
    // what was last set for it — resolution, prompts, sampler, toggles, the lot —
    // rather than resetting to the family default or bleeding one preset's values
    // into another. It used to be one shared `gen`: only a four-field sampling
    // subset survived a round-trip and everything else was reset (and shared
    // meanwhile). This map is PERSISTED (Prefs key `genByModel`, saved and
    // restored alongside `gen`), so a preset's settings also survive a relaunch.
    // LoRAs stay App-side (cleared per switch by selectModel) and the dropped
    // input image is deliberately one shared slot — neither lives in `gen`.
    property var genByModel: ({})
    property bool modelSamplingOnly: false
    property bool keepModelDraft: false

    function pickModel(index) {
        if (index === App.selectedIndex) return
        keepModelDraft = modelSamplingOnly && defaultsFor !== ""
        try {
            App.selectModel(index)
        } finally {
            keepModelDraft = false
        }
    }

    function withModelSampling(preset) {
        var draft = clone(gen)
        for (var field of App.modelSamplingFields) draft[field] = preset[field]
        draft.multiple = preset.multiple
        draft.promptTransform = preset.promptTransform
        var size = App.dims(draft.aspectW + ":" + draft.aspectH, draft.megapixels, draft.multiple)
        draft.width = size.width
        draft.height = size.height
        return draft
    }

    // A deep-enough copy of the live `gen` to stash: `clone` is shallow, so the
    // nested `ms` block has to be copied too or a later setMs would reach into a
    // stashed preset's settings.
    function snapshotGen() {
        var out = clone(gen)
        out.ms = clone(gen.ms)
        return out
    }

    // Migrate the original three timing presets when explicit bounds are absent.
    function referenceRange(p) {
        var phase = ["early", "middle", "late"].indexOf(p.reference_phase || "early")
        return { reference_start: p.reference_start !== undefined ? p.reference_start : Math.max(0, phase)/3,
                 reference_end: p.reference_end !== undefined ? p.reference_end : (Math.max(0, phase)+1)/3 }
    }

    // Lay remembered settings over the current shape, retaining new defaults.
    function mergeGen(base, saved) {
        var g = clone(base)
        g.reference_phase = "early"
        g.slg_single_layers = "22"; g.slg_start_percent = 0; g.slg_end_percent = 1
        for (var k in saved) if (k !== "ms" && g[k] !== undefined) g[k] = saved[k]
        Object.assign(g, referenceRange(saved))
        g.ms = clone(base.ms)
        if (saved.ms) for (var mk in saved.ms) if (g.ms[mk] !== undefined) g.ms[mk] = saved.ms[mk]
        return g
    }

    function applyDefaults() {
        if (App.selectedName === root.defaultsFor) {
            // Startup restores both `gen` and `defaultsFor` before the model
            // list arrives. That normally avoids resetting a remembered
            // preset, but it also used to leave an obsolete family grammar
            // untouched forever. Reconcile this derived wire contract even on
            // that fast path; ordinary prompt/sampler settings still remain
            // exactly as saved.
            var current = App.modelDefaults()
            if (current && current.promptTransform !== undefined
                    && gen.promptTransform !== current.promptTransform) {
                var known = clone(gen)
                known.promptTransform = current.promptTransform
                gen = known
                if (root.restored) saveSoon.restart()
            }
            if (current && current.multiple) {
                var sizeGen = clone(gen)
                sizeGen.multiple = current.multiple
                var dimensions = App.dims(sizeGen.aspectW + ":" + sizeGen.aspectH, sizeGen.megapixels, sizeGen.multiple)
                restoreSize(sizeGen, Object.assign({}, sizeGen, dimensions))
                sizeGen.width = dimensions.width; sizeGen.height = dimensions.height
                gen = sizeGen
            }
            return
        }

        // A preset we already have settings for: restore them wholesale. This is
        // the round-trip case, and (via the persisted map) the relaunch case too.
        var saved = App.selectedName !== "" ? root.genByModel[App.selectedName] : undefined
        if (saved) {
            if (root.defaultsFor) root.genByModel[root.defaultsFor] = snapshotGen()
            root.defaultsFor = App.selectedName
            var g = mergeGen(gen, saved)
            // `promptTransform` is the family's wire contract, not a setting:
            // Anima changed from `single_line` to `danbooru` after old presets
            // had already persisted the former. Letting that stale derived
            // value win disables completion and loses the tag spelling pass.
            // `danbooru_prompt` remains single-line itself.
            var d = App.modelDefaults()
            if (d && d.promptTransform !== undefined) g.promptTransform = d.promptTransform
            if (d && d.multiple) g.multiple = d.multiple
            if (keepModelDraft) {
                g.ms = Object.assign({}, defaultSamplingPatch, d.model_sampling, saved.ms)
                gen = withModelSampling(g)
                if (root.restored) saveSoon.restart()
                return
            }
            var savedDims = App.dims(g.aspectW + ":" + g.aspectH, g.megapixels, g.multiple)
            restoreSize(g, Object.assign({}, g, savedDims))
            gen = g
            materializeSeedPolicy()
            recomputeDims()
            if (root.restored) saveSoon.restart()
            return
        }

        // First time on this preset: seed it from the family's defaults. The
        // modelDefaults() gate stays BEFORE defaultsFor is touched, so the startup
        // pass (no model loaded yet) leaves the restored session's defaultsFor
        // alone and does not overwrite what was just restored.
        var d = App.modelDefaults()
        if (!d || !d.steps) return
        if (root.defaultsFor) root.genByModel[root.defaultsFor] = snapshotGen()
        root.defaultsFor = App.selectedName
        var g = clone(gen)
        g.moss_layout = ({})
        g.slg_single_layers = d.slg_single_layers !== undefined ? d.slg_single_layers : "22"
        g.slg_start_percent = 0; g.slg_end_percent = 1
        g.moss_turbo_strength = d.moss_turbo_strength !== undefined ? d.moss_turbo_strength : 1.0
        g.system_prompt = d.system_prompt !== undefined ? d.system_prompt : ""
        g.krea_sampling = d.krea_sampling || "native"
        g.krea_shift = d.krea_shift !== undefined ? d.krea_shift : 1.15
        g.reference_fit = d.reference_fit || "normal"
        g.reference_positive = d.reference_positive !== false
        g.reference_negative = d.reference_negative !== false
        g.reference_megapixels = d.reference_megapixels || 0.25
        g.reference_phase = d.reference_phase || "early"
        Object.assign(g, referenceRange(d))
        g.useReferences = false
        g.steps = d.steps
        // A video family has no CFG at all (BasicGuider takes none), so it
        // declares no default for it — keep what was there rather than writing
        // an undefined into the settings every time such a model is selected.
        if (d.cfg !== undefined) g.cfg = d.cfg
        g.denoise = d.denoise !== undefined ? d.denoise : 1.0
        if (d.duration !== undefined) g.duration = d.duration
        if (d.fps !== undefined) g.fps = d.fps
        g.sampler_name = d.sampler_name; g.scheduler = d.scheduler
        var a = parseAspect(d.aspect)
        g.aspectW = a[0]; g.aspectH = a[1]
        g.megapixels = d.megapixels; g.multiple = d.multiple
        g.negpip = d.toggles && d.toggles.negpip === true
        g.modelSampling = d.toggles && d.toggles.model_sampling === true
        if (d.model_sampling) {
            var m = clone(keepModelDraft ? defaultSamplingPatch : g.ms)
            for (var k in d.model_sampling) m[k] = d.model_sampling[k]
            g.ms = m
        }
        g.promptTransform = d.promptTransform
        var wh = App.dims(g.aspectW + ":" + g.aspectH, g.megapixels, g.multiple)
        g.width = wh.width; g.height = wh.height
        gen = keepModelDraft ? withModelSampling(g) : g
        if (root.restored) saveSoon.restart()
    }

    function restoreSize(g, source) {
        if (!(source.width > 0 && source.height > 0)) return
        var size = App.sizeControls(source.width, source.height, g.multiple, source)
        g.aspectW = size.aspectW
        g.aspectH = size.aspectH
        g.megapixels = size.megapixels
    }

    // The ONE place width/height are computed. Every control that can change
    // the size (both aspect boxes, MP, and a family default landing) ends here,
    // so the header badge, the "= WxH" readout and what submit() sends are the
    // same three numbers by construction.
    function recomputeDims() {
        var g = clone(gen)
        var wh = App.dims(g.aspectW + ":" + g.aspectH, g.megapixels, g.multiple)
        g.width = wh.width; g.height = wh.height
        gen = g
    }

    function submit() {
        var g = gen
        // EDIT SENDS THE PROMPT AND THE SEED, and lets the family's edit block
        // supply the rest (steps, cfg, shift, the pixel budget). The controls
        // for those are not on screen in this mode, so sending `gen`'s values
        // would submit numbers he was never shown — the graph would run at
        // whatever the last image family left behind.
        if (App.isEdit) {
            var editParams = {
                edit: true,
                positive: g.positive, wildcard_independent: root.independentWildcards,
                editNoScale: g.editNoScale, editMegapixels: g.editMegapixels,
                seed: g.seed, randomSeed: g.randomSeed, reuseSeed: g.reuseSeed
            }
            if (App.editSampling) {
                editParams.negative = g.negative
                editParams.steps = g.steps
                editParams.cfg = g.cfg
                editParams.sampler_name = g.sampler_name
                editParams.scheduler = g.scheduler
                editParams.denoise = g.denoise
            }
            if (App.editPatches) {
                editParams.toggles = {negpip: g.negpip, model_sampling: g.modelSampling}
                editParams.model_sampling = g.ms
            }
            App.generate(editParams, g.count)
            return
        }
        // A video job is a different set of controls, not a superset: one
        // prompt, a duration instead of a batch, no CFG and no patches. Sending
        // the image fields anyway would have painter claim settings the video
        // graph never reads.
        // A still is the video controls minus time: no duration, no frames,
        // and the size is painter's own aspect + MP.
        if (App.isVideo && g.still) {
            App.generate({
                positive: g.positive, wildcard_independent: root.independentWildcards, still: true,
                steps: g.steps, denoise: g.denoise,
                sampler_name: g.sampler_name, scheduler: g.scheduler,
                seed: g.seed, randomSeed: g.randomSeed, reuseSeed: g.reuseSeed,
                megapixels: g.megapixels,
                width: g.width, height: g.height
            }, g.count)
            return
        }
        if (App.isVideo) {
            App.generate({
                positive: g.positive, wildcard_independent: root.independentWildcards,
                steps: g.steps, denoise: g.denoise,
                sampler_name: g.sampler_name, scheduler: g.scheduler,
                seed: g.seed, randomSeed: g.randomSeed, reuseSeed: g.reuseSeed,
                duration: g.duration, fps: g.fps,
                megapixels: g.megapixels,
                width: g.width, height: g.height,
                use_input_image: g.useInputImage,
                use_last_frame: g.useLastFrame
            }, g.count)
            return
        }
        var imageParams = {
            wildcard_independent: root.independentWildcards,
            positive: g.positive, negative: g.negative, moss_layout: App.layoutSupport ? (g.moss_layout || {}) : ({}),
            steps: g.steps, cfg: g.cfg, denoise: g.denoise,
            sampler_name: g.sampler_name, scheduler: g.scheduler,
            seed: g.seed, randomSeed: g.randomSeed, reuseSeed: g.reuseSeed,
            batch_size: g.batch_size,
            width: g.width, height: g.height,
            aspectW: g.aspectW, aspectH: g.aspectH, megapixels: g.megapixels,
            toggles: ({ negpip: g.negpip, model_sampling: g.modelSampling }),
            model_sampling: g.ms
        }
        if (App.layoutSupport) {
            imageParams.slg_single_layers = g.slg_single_layers
            imageParams.slg_start_percent = g.slg_start_percent
            imageParams.slg_end_percent = g.slg_end_percent
        }
        if (App.turboLora) imageParams.moss_turbo_strength = g.moss_turbo_strength
        if (App.encoderControls) {
            imageParams.system_prompt = g.system_prompt
            imageParams.krea_sampling = g.krea_sampling
            imageParams.krea_shift = g.krea_shift
        }
        if (App.referenceImages) {
            imageParams.reference_megapixels = g.reference_megapixels
            if (App.layoutSupport) {
                imageParams.reference_fit = g.reference_fit
                imageParams.reference_positive = g.reference_positive
                imageParams.reference_negative = g.reference_negative
                imageParams.reference_start = g.reference_start
                imageParams.reference_end = g.reference_end
            }
            imageParams.use_reference_images = g.useReferences
        }
        App.generate(imageParams, g.count)
    }

    Connections {
        target: App
        function onModelChanged() {
            root.applyDefaults()
            if (!root.lorasRestored && App.selectedName !== "") {
                root.lorasRestored = true
                App.restoreLoras(root.startupLoras)
            }
        }
        function onLayoutEdited(model, document) {
            if (model !== App.selectedName) { toast.show("The model changed while editing the layout.", true); return }
            var g = root.clone(root.gen)
            g.moss_layout = document
            g.positive = document.summary.caption
            // Preserve the requested ratio/budget through ordinary region edits.
            if (document.width !== g.width || document.height !== g.height) {
                restoreSize(g, document)
            }
            root.gen = g
            root.recomputeDims()
        }
        function onToast(msg, isError) { toast.show(msg, isError) }
    }

    // ---------------------------------------------------------------- panes

    // Explicit rects rather than a Row, because the divider between them is
    // DRAGGABLE and the two panes are sized from one ratio — the same shape as
    // filer's splitter (apps/filer/qml/Main.qml), including the 4px bar with a
    // ±3px grab margin and the accent-on-hover.
    // results, and the preview above them
    // THE WINDOW IS DRAGGED BY ITS CHROME, AND ONLY BY ITS CHROME.
    //
    // Oxygen's WindowManager drags a window from any empty part of it — the
    // menubar and toolbar, which is right, but also every unclaimed pixel of
    // this QML, which is not: a press on a panel's background or between two
    // thumbnails moved the whole window. It reaches the QML by filtering the
    // window contentItem, which only sees a press NOTHING IN HERE ACCEPTED. So
    // this catcher sits under the entire app and accepts them, and the drag is
    // left to the widget chrome above, where it belongs (his rule, 2026-08-22:
    // "only ... the empty area at the top of the window, NOT anywhere else").
    //
    // Bottom of the z-order on purpose: every real control still sees its own
    // press first, and this only ever gets what would otherwise have fallen
    // through to the compositor.
    MouseArea {
        anchors.fill: parent
        z: -1000
        acceptedButtons: Qt.LeftButton
        onPressed: function (m) { m.accepted = true }
    }

    ResultsPane {
        id: results
        app: root
        x: root.split ? controls.width + root.splitterW : 0
        // Native window chrome sits above the entire QML scene.
        y: menuBar.height
        width: root.split ? root.paneLeadW : root.width
        height: parent.height - root.barH - menuBar.height
        visible: !root.showParams || root.split || root.view === 1
    }

    Rectangle {
        id: splitBar
        visible: root.split
        z: 10
        x: controls.width
        y: menuBar.height
        width: root.splitterW
        // Stops at the status bar: a handle drawn over it also GRABS over it,
        // so the last 26px of the divider swallowed clicks meant for the bar.
        height: parent.height - root.barH - menuBar.height
        // NO LINE UNDER PLASMA. A KDE sidebar's splitter is invisible until you
        // are on it — Dolphin, Kate and Okular all draw nothing there — so the
        // handle keeps its width, its ±3px grab margin and its resize cursor,
        // and gives up only the rule down the middle of the window. The
        // Hyprland look keeps its divider (docs/DESIGN.md §5.6).
        color: root.plasma
               ? "transparent"
               : (splitDrag.pressed || splitDrag.containsMouse ? Theme.accent
                                                               : Theme.border)

        MouseArea {
            id: splitDrag
            objectName: "parameterSplitHandle"
            anchors.fill: parent
            // a 4px divider is a 10px grab target, across the divider
            anchors.leftMargin: -3
            anchors.rightMargin: -3
            hoverEnabled: true
            cursorShape: Qt.SplitHCursor
            preventStealing: true
            onPositionChanged: function (m) {
                if (!pressed) return
                var p = mapToItem(root, m.x, m.y)
                root.splitRatio = Math.max(0, Math.min(1,
                    1 - p.x / Math.max(1, root.width - root.splitterW)))
            }
            // Written on release, not on every pixel of the drag: a ratio is one
            // decision, not sixty file writes.
            onReleased: Prefs.set("splitRatio", root.splitRatio)
            // Double-click restores the default share, since a handle dragged
            // to an edge is otherwise hard to get back.
            onDoubleClicked: {
                root.splitRatio = root.splitDefault
                Prefs.set("splitRatio", root.splitRatio)
            }
        }
    }

    // Parameters lead; results use the remaining space on the right.
    Loader {
        id: controls
        active: root.showParams
        x: 0
        y: menuBar.height
        width: root.split ? root.width - root.paneLeadW - root.splitterW : root.width
        height: parent.height - y
        visible: root.showParams && (root.split || root.view === 0)
        sourceComponent: ParamsPane {
            app: root
            // The QueueBar is drawn over the bottom of this column in the
            // Hyprland roof; under Plasma the status bar is the window's own
            // and takes no room from the content.
            bottomInset: root.barH
        }
    }

    readonly property var inspection: typeof App.inspection !== "undefined" ? App.inspection : null
    readonly property string inspectionTarget: root.inView ? root.selOne
        : (results.preview.open && !results.preview.showLive ? results.preview.source : "")
    readonly property string inspectionPath: showHeatmap ? inspectionTarget : ""
    property bool showHeatmap: false
    onShowHeatmapChanged: {
        if (inspection) inspection.setViewing(showHeatmap)
        pushButtons()
    }
    onInspectionPathChanged: if (inspection) inspection.load(inspectionPath)
    Connections {
        target: root.inspection
        function onChanged() { root.pushButtons() }
    }

    property bool showParameterCompare: false
    ParameterCompare {
        visible: root.showParameterCompare
        z: 30
        x: root.split ? controls.width + root.splitterW : 0
        y: controls.y
        width: controls.width
        height: root.height - root.barH - y
        params: root.selParams
        path: root.selOne
    }

    // ------------------------------------------------------------- overlays

    // The status bar owns the bottom strip of the window; the splitter stops
    // above it (see splitBar) rather than crossing it, which put a drag target
    // on top of the generate button.
    // The status strip. Under Plasma it is a real QStatusBar on the QMainWindow
    // (pylib/kdeshell.py), fed by `statusLine`/`statusProgress` below, so this
    // one stands down and gives its 26px back to the content.
    readonly property bool plasma: (typeof DeskStyle !== "undefined" && DeskStyle)
                                   ? DeskStyle.plasma === true : false
    readonly property int barH: plasma ? 0 : 26

    // What that native status bar says. QueueBar is the Hyprland roof's richer
    // strip (node, rate, ETA, queue) and a KDE status bar is one line, so this
    // is the SUMMARY of the same state, not a second source of it.
    // A CLOCK, the way the queue strip writes one.
    function clockText(seconds) {
        var t = Math.max(0, Math.floor(seconds))
        var r = t % 60
        return Math.floor(t / 60) + ":" + (r < 10 ? "0" : "") + r
    }

    // The left of the status bar. While a job runs the PROGRESS BAR takes this
    // room (see `statusProgressText`); the moment it is over, the one number
    // the run produced takes its place and nothing else — his rule, 2026-08-22:
    // "when a generation is finished, that section of text should only read how
    // long it took the gen to complete".
    readonly property string statusLine: {
        if (!App.busy && App.lastElapsed > 0) return "took " + root.clockText(App.lastElapsed)
        return App.ready ? App.status : (App.status + " …")
    }

    // ...and what the bar itself says while it is running: how far, how fast,
    // how long. it/s above one a second and s/it below, the convention samplers
    // print, so the number in front stays readable (QueueBar says the same).
    readonly property string statusProgressText: {
        if (!App.busy) return ""
        var bits = [Math.round(Math.max(0, App.progress) * 100) + "%"]
        if (App.rate > 0)
            bits.push(App.rate >= 1 ? App.rate.toFixed(2) + " it/s"
                                    : (1 / App.rate).toFixed(2) + " s/it")
        bits.push(root.clockText(App.elapsed))
        return bits.join("   ·   ")
    }
    // ...and the RIGHT-hand end of it: the standing facts, which is where a KDE
    // status bar keeps them (Dolphin's free space, Okular's page count). The
    // left is what is happening; putting both in one string made it a sentence
    // to read rather than something to glance at.
    readonly property string statusRight: {
        var bits = []
        // WHAT YOU ARE LOOKING AT, before the tally of what there is — [his]
        // "in individual output view it should display the resolution of the
        // output and, if video, the duration - to the left of the number of
        // outputs". Only in View: over the grid there is no one output for it
        // to describe. `OutputView` measures it off the decode itself, so it
        // fills in a moment after the picture does rather than being read
        // twice from the file.
        if (root.inView && results.output.infoText !== "")
            bits.push(results.output.infoText)
        // The output tally used to be a line of text over the grid; it is one
        // number about what is on screen, which is what a status bar is for.
        var sel = results.gallery.selection.length
        bits.push(sel > 1 ? (sel + " of " + Gallery.count + " selected")
                          : (Gallery.count + (Gallery.count === 1 ? " output"
                                                                  : " outputs")))
        if (App.selectedName) bits.push(App.selectedName)
        if (App.queue > 0) bits.push("queued " + App.queue)
        return bits.join("  ·  ")
    }
    // -1 when nothing is running: a KDE status bar shows no progress bar at all
    // rather than an empty one (docs/DESIGN.md §10 — never draw a control that
    // says nothing).
    readonly property real statusProgress: App.busy ? App.progress : -1

    QueueBar {
        visible: !root.plasma
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: root.barH
    }

    // Not a centred modal: it slides out from the "st" titlebar cell that owns
    // it, the way player's and surfer's do (docs/DESIGN.md §7.4). It owns its own
    // visibility off `open` — assigning `visible` from here would override the
    // slide's binding.
    SettingsDrawer {
        id: settings
        anchors { top: menuBar.bottom; left: parent.left
                  right: parent.right; bottom: parent.bottom }
        open: root.showSettings
        onClosed: root.showSettings = false
    }

    Rectangle {
        id: toast
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 40
        width: Math.min(msg.implicitWidth + 24, root.width - 60)
        height: 30
        opacity: 0
        color: Theme.bgAlt
        radius: Theme.rounding
        border.color: error ? Theme.crit : Theme.border
        border.width: Theme.ctrlBorder
        property bool error: false

        function show(text, isError) {
            msg.text = text
            error = isError === true
            fade.restart()
        }

        PixelText {
            id: msg
            anchors.centerIn: parent
            width: parent.width - 20
            elide: Text.ElideRight
            color: parent.error ? Theme.crit : Theme.text
        }

        // The two FADES go through motion.ms() so they follow reduceMotion and
        // animSpeed like everything else (docs/DESIGN.md §6.2 — "never write a
        // duration literal into a widget"). They keep their own lengths rather
        // than taking slideMs: §6.2.1 lists a crossfade as a deliberate
        // non-participant, because opacity has no travel to read.
        //
        // The PAUSE deliberately does NOT scale. It is how long the message is
        // READABLE, not motion — and under reduceMotion `ms()` returns 0, which
        // would blink the toast out of existence the moment it appeared. That is
        // §10: a report the user cannot read is a report that did not happen.
        SequentialAnimation {
            id: fade
            NumberAnimation { target: toast; property: "opacity"; to: 1; duration: motion.ms(120) }
            PauseAnimation { duration: 3200 }
            NumberAnimation { target: toast; property: "opacity"; to: 0; duration: motion.ms(400) }
        }
    }

    // -------------------------------------------------------------- chrome

    // `actions` is the shared verb table. Hyprvtb reads id/label/state/tip/
    // bottom from the rows marked `tb:`; the KDE menubar/toolbar reads the
    // richer menu fields. Unknown keys are inert, which is what lets one array
    // serve both.
    //
    // Labels stay short and lowercase for the titlebar (`docs/DESIGN.md`
    // §12.1), while menu rows can expose the full wording. Disabled rows stay
    // visible so the action set remains learnable; `hidden` is the deliberate
    // exception for verbs that only make sense in one output mode (§10.1).
    readonly property var actions:
        root.allActions.filter((a) => a === "-" || a.hidden !== true)

    readonly property var allActions: [
        // ------------------------------------------------------------- file
        // GENERATE STAYS LIVE WHILE ONE IS RUNNING, because ComfyUI has a
        // queue and pressing this again is how you fill it — [his] "allow the
        // user to queue generations, currently they are unable to". It used to
        // grey out on `App.busy`, which also took Ctrl+Return away (a disabled
        // QAction swallows its shortcut), so a second job could not be asked
        // for at all. The word changes instead: what the press does is queue.
        { id: "gen",  label: "gen",  tb: true, state: 0,
          tip: App.busy ? "Queue" : "Generate",
          menuText: App.busy ? "Queue" : "Generate",
          menu: "file", icon: App.busy ? "list-add" : "media-playback-start",
          bar: true, barText: (App.busy ? "Queue" : "Generate") + " " + root.gen.count, shortcut: "Ctrl+Return" },
        { id: "stop", label: "x",    tb: true, state: App.busy || App.jobQueue.rows.length > 0 ? 0 : 2,
          tip: "Cancel queued jobs", barText: "Cancel", menu: "file", icon: "process-stop",
          bar: true, shortcut: "Ctrl+." },
        "-",
        { id: "open", tip: "Open in Viewer", menu: "file",
          icon: "document-open", state: root.selOne === "" ? 2 : 0 },
        { id: "folder", tip: "Open Output Folder", menu: "file",
          icon: "folder-open" },
        // The input well, from a file dialog rather than only a drop or a
        // paste. Offered only where there IS a well to fill (docs/DESIGN.md §10).
        { id: "import", tip: "Import Image…", menu: "file",
          icon: "document-import", shortcut: "Ctrl+O",
          state: (App.isEdit || (App.isVideo && !gen.still) || App.optionalEditImage || App.referenceImages) ? 0 : 2 },
        // ------------------------------------------------------------- edit
        { id: "undo", tip: "Undo", menu: "edit", icon: "edit-undo", shortcut: "Ctrl+Z",
          state: root.textFocused && root.Window.activeFocusItem.canUndo ? 0 : 2 },
        { id: "redo", tip: "Redo", menu: "edit", icon: "edit-redo", shortcut: "Ctrl+Shift+Z",
          state: root.textFocused && root.Window.activeFocusItem.canRedo ? 0 : 2 },
        "-",
        // The gallery's right-click verbs, hoisted: the same three subsets of a
        // finished job (its words, its numbers, both) plus its prompt on the
        // clipboard. They act on the selected output, and there being no
        // selection is what greys them.
        { id: "injall", label: "use", tip: "Use Settings", menu: "edit", bar: true, barText: "Use Settings", tb: true,
          icon: "edit-paste", state: root.selParams ? 0 : 2 },
        { id: "compareparams", label: "cmp", tip: "Compare Settings", menu: "edit",
          icon: "view-split-left-right", bar: true, barText: "Compare Settings", tb: true,
          checkable: true, state: root.showParameterCompare ? 1 : root.selOne !== "" ? 0 : 2 },
        { id: "heatmap", label: "map", menuText: "Token Heatmap", tip: root.inspection ? root.inspection.status : "Token Heatmap", menu: "view",
          icon: "view-preview", bar: true, barText: "Heatmap", tb: true, checkable: true,
          state: root.showHeatmap ? 1 : root.inspectionTarget.toLowerCase().endsWith(".png") ? 0 : 2 },
        { id: "injprompt", tip: "Reuse Prompt", menu: "edit",
          state: root.selParams ? 0 : 2 },
        { id: "injparams", tip: "Reuse Parameters", menu: "edit",
          state: root.selParams ? 0 : 2 },
        "-",
        { id: "copyprompt", tip: "Copy Prompt", menu: "edit", icon: "edit-copy",
          state: root.selOne === "" ? 2 : 0 },
        { id: "clearprompt", tip: "Clear Prompt", menu: "edit",
          icon: "edit-clear", state: root.gen.positive === "" ? 2 : 0 },
        // ------------------------------------------------------------- view
        // Parameters and Gallery are a RADIO PAIR — Gwenview's Browse/View —
        // so `group` makes them exclusive in the menu and the toolbar instead
        // of two checkboxes that can both be off.
        // THE TITLEBAR'S PANE SWITCH, and only the titlebar's. These two cells
        // are how the Hyprland roof alternates the panes on a window too narrow
        // to split (docs/DESIGN.md §5.6); the KDE face says the same thing once,
        // as the `params` tool-view toggle below, and two menu rows called
        // "Parameters" would have been one too many. No `menu:`, no `bar:`.
        { id: "p",    label: "p",    tb: true, state: root.view === 0 ? 1 : 0,
          tip: "Parameters" },
        { id: "g",    label: "g",    tb: true, state: root.view === 1 ? 1 : 0,
          tip: "Gallery" },
        { id: "pv",   label: "pv",   tb: true, state: root.showPreview ? 1 : 0,
          tip: "Preview viewport", menu: "view", icon: "document-preview",
          checkable: true, shortcut: "F8" },
        { id: "params", tip: "Parameters", menu: "view",
          icon: "view-split-left-right", checkable: true,
          state: root.showParams ? 1 : 0, shortcut: "F7" },
        "-",
        // Browse and View are the second radio pair, and the one that decides
        // what the results pane IS.
        { id: "browse", tip: "Browse", menu: "view", icon: "view-list-icons",
          checkable: true, group: "mode", state: root.inView ? 0 : 1 },
        { id: "viewone", tip: "View", menu: "view", icon: "view-preview",
          checkable: true, group: "mode",
          state: root.inView ? 1 : (root.selOne === "" && Gallery.count === 0 ? 2 : 0) },
        "-",
        // Zoom is the View mode's, and a clip has none (OutputView.qml).
        { id: "zoomin", tip: "Zoom In", menu: "view", icon: "zoom-in",
          shortcut: "@ZoomIn", state: root.canZoom ? 0 : 2 },
        { id: "zoomout", tip: "Zoom Out", menu: "view", icon: "zoom-out",
          shortcut: "@ZoomOut", state: root.canZoom ? 0 : 2 },
        { id: "zoomfit", tip: "Fit to Window", menu: "view", icon: "zoom-fit-best",
          shortcut: "Ctrl+0", state: root.canZoom ? 0 : 2 },
        { id: "zoom100", tip: "Actual Size", menu: "view", icon: "zoom-original",
          shortcut: "Ctrl+Shift+0", state: root.canZoom ? 0 : 2 },
        "-",
        // ONLY WHERE THERE IS SOMETHING TO COMPARE — an edit output in View or Browse,
        // whose before-image this machine can find. [his] "the compare button
        // should only show when the output viewed is an edit". Everywhere else
        // it is a switch for a thing that cannot happen, which is worse than no
        // switch at all; `hidden` is read by `actions` below.
        { id: "compare", tip: "Compare", menu: "view", icon: "view-split-left-right",
          checkable: true,
          hidden: !root.canCompare,
          state: root.showCompare ? 1 : 0,
          menuText: "Compare before/after" },
        "-",
        // HOW MANY COLUMNS THE GRID LAYS OUT — a radio set, `auto` being the
        // width-driven default the grid has always used (a cell near 210px).
        // [his] "give the user the option to select how many colums are shown
        // in the browser". Remembered, like the other view choices.
        { id: "cols0", tip: "Columns: Automatic", menu: "view",
          menuText: "Columns: Automatic", checkable: true, group: "cols",
          state: root.gridColumns === 0 ? 1 : 0 },
        { id: "cols1", tip: "Columns: 1", menu: "view", menuText: "Columns: 1",
          checkable: true, group: "cols", state: root.gridColumns === 1 ? 1 : 0 },
        { id: "cols2", tip: "Columns: 2", menu: "view", menuText: "Columns: 2",
          checkable: true, group: "cols", state: root.gridColumns === 2 ? 1 : 0 },
        { id: "cols3", tip: "Columns: 3", menu: "view", menuText: "Columns: 3",
          checkable: true, group: "cols", state: root.gridColumns === 3 ? 1 : 0 },
        { id: "cols4", tip: "Columns: 4", menu: "view", menuText: "Columns: 4",
          checkable: true, group: "cols", state: root.gridColumns === 4 ? 1 : 0 },
        { id: "cols5", tip: "Columns: 5", menu: "view", menuText: "Columns: 5",
          checkable: true, group: "cols", state: root.gridColumns === 5 ? 1 : 0 },
        { id: "cols6", tip: "Columns: 6", menu: "view", menuText: "Columns: 6",
          checkable: true, group: "cols", state: root.gridColumns === 6 ? 1 : 0 },
        "-",
        { id: "full", tip: "Full Screen", menu: "view", icon: "view-fullscreen",
          checkable: true, state: App.fullScreen ? 1 : 0, shortcut: "@FullScreen" },
        // --------------------------------------------------------------- go
        // Alt+Left/Right rather than PgUp/PgDown for the MENU rows: a window
        // shortcut on a paging key takes it away from every text box in the
        // window. The paging keys are bound in QML instead, gated on being in
        // View with nothing focused.
        // BACK LEAVES THE OUTPUT, FORWARD RETURNS TO IT. The browse grid keeps
        // its place — the selection never moved — so Back is "where I was" and
        // Forward is "the one I was looking at", which is what those two keys
        // mean everywhere else.
        { id: "back", tip: "Back", menu: "go", icon: "go-previous-view",
          shortcut: "@Back", state: root.inView ? 0 : 2 },
        { id: "forward", tip: "Forward", menu: "go", icon: "go-next-view",
          shortcut: "@Forward",
          state: (!root.inView && (root.selOne !== "" || Gallery.count > 0)) ? 0 : 2 },
        "-",
        // ...and these two walk the outputs themselves. No menu shortcut: the
        // paging keys are bound in QML, gated on being in View, because a
        // window shortcut on PgUp takes it from every text box in the window.
        { id: "prev", tip: "Previous Output", menu: "go", icon: "go-previous",
          state: root.canStep ? 0 : 2 },
        { id: "next", tip: "Next Output", menu: "go", icon: "go-next",
          state: root.canStep ? 0 : 2 },
        // ------------------------------------------------------------ tools
        { id: "backendstart", tip: "Start Backend", menu: "tools",
          icon: "system-run", state: App.backendRunning ? 2 : 0 },
        { id: "backendstop", tip: "Stop Backend", menu: "tools",
          icon: "process-stop", state: App.backendRunning ? 0 : 2 },
        "-",
        { id: "rescan", tip: "Rescan Models", menu: "tools",
          icon: "view-refresh", shortcut: "Ctrl+R" },
        { id: "unload", tip: "Unload Models", menu: "tools",
          icon: "edit-clear-history", state: App.backendRunning ? 0 : 2 },
        // --------------------------------------------------------- settings
        { id: "independentwildcards", tip: "Independent Wildcard Occurrences", menu: "settings",
          checkable: true, state: root.independentWildcards ? 1 : 0 },
        { id: "set",  label: "st",   tb: true, state: root.showSettings ? 1 : 0,
          tip: "Settings", bottom: true, menu: "settings",
          menuText: "Configure painter…", icon: "configure",
          shortcut: "@Preferences" }
    ]

    // The KDE menubar's menu order. `help` is appended by kdeshell, after
    // whatever an app names here (pylib/kdeshell.py MENU_ORDER).
    readonly property var menuOrder: ["file", "edit", "view", "go", "tools", "settings"]

    // What the hyprvtb titlebar column gets: the six cells it had before this
    // table grew a menubar's worth of rows around them. Keep a separator only
    // when it actually sits between two titlebar cells: `actions` also holds
    // the menubar's group dividers, and sending those through made hyprvtb draw
    // orphan hairlines in the titlebar column.
    readonly property var tbButtons: {
        const out = []
        let pendingSeparator = false
        for (const action of root.actions) {
            if (action === "-") {
                pendingSeparator = out.length > 0
            } else if (action.tb === true) {
                if (pendingSeparator)
                    out.push("-")
                out.push(action)
                pendingSeparator = false
            }
        }
        return out
    }

    // The selected output, for the rows above that act on one. A multi-select
    // has no single answer, so it counts as none (the gallery's own right-click
    // still handles the set).
    //
    // AND NEITHER HAS THE RUNNING JOB. Its row is selectable — that is how the
    // preview viewport is pointed back at the generation in flight — but it is
    // not a file, so every verb that takes one (open, view, inject, reuse, copy
    // prompt, the walk keys) reads it as nothing selected and greys out on its
    // own, with no branch of its own to forget.
    readonly property string selOne: (results.gallery.selection.length === 1
                                      && !Gallery.isLive(results.gallery.selection[0]))
                                     ? results.gallery.selection[0] : ""
    // ...and the parameters stored in it, which is what "reuse" needs and what
    // a file written by something else does not have.
    readonly property var selParams: root.selOne === "" ? null
        : Gallery.paramsAt(Gallery.indexOf(root.selOne))

    function pushButtons() {
        Titlebar.setButtons(root.tbButtons)
        Titlebar.setFooter(App.queue > 0 ? ("Q" + App.queue) : "")
        Titlebar.setLoading(App.busy)
    }

    // ONE handler, TWO chromes: the hyprvtb titlebar column clicks it, and in a
    // Plasma session `menuBar` does (qmlcommon/DeskMenuBar.qml). Same ids.
    function tbAction(id) {
        if (id === "undo" || id === "redo") {
            var editor = root.Window.activeFocusItem
            if (root.textFocused && editor[id] !== undefined) editor[id]()
            return
        }
        if (id === "gen") root.submit()
        else if (id === "stop") App.cancelQueued()
        else if (id === "p") root.view = 0
        else if (id === "g") root.view = 1
        else if (id === "pv") root.showPreview = !root.showPreview
        else if (id === "params") {
            root.showParams = !root.showParams
            // On a window too narrow to split, the panes alternate — so the
            // toggle has to say which one is on screen as well, or turning the
            // parameters on would leave the gallery there and nothing to do.
            root.view = root.showParams ? 0 : 1
        }
        else if (id === "independentwildcards") root.independentWildcards = !root.independentWildcards
        else if (id === "set") root.showSettings = !root.showSettings
        else if (id === "open") { if (root.selOne !== "") App.openExternally(root.selOne) }
        else if (id === "folder") App.openFolder()
        else if (id === "copyprompt") { if (root.selOne !== "") App.copyPrompt(root.selOne) }
        else if (id === "clearprompt") root.set("positive", "")
        else if (id === "import") importDialog.open()
        else if (id === "browse") root.inView = false
        else if (id === "viewone") root.enterView("")
        else if (id === "zoomin") results.output.zoomIn()
        else if (id === "zoomout") results.output.zoomOut()
        else if (id === "zoomfit") results.output.zoomFit()
        else if (id === "zoom100") results.output.zoomActual()
        else if (id === "full") App.toggleFullScreen()
        else if (id === "back") root.inView = false
        else if (id === "forward") root.enterView("")
        else if (id === "heatmap") root.showHeatmap = !root.showHeatmap
        else if (id === "compareparams") root.showParameterCompare = !root.showParameterCompare
        else if (id === "compare") root.showCompare = !root.showCompare
        else if (id.indexOf("cols") === 0) root.gridColumns = parseInt(id.substring(4))
        else if (id === "prev") root.stepOutput(-1)
        else if (id === "next") root.stepOutput(1)
        else if (id === "rescan") App.rescan()
        else if (id === "backendstart") App.startBackend()
        else if (id === "backendstop") App.stopBackend()
        else if (id === "unload") App.unloadModels()
        // The three reuse verbs are the gallery menu's, on the selected output.
        // `view = 0` after, because injecting settings you cannot see happen is
        // the same as not reporting it (docs/DESIGN.md §10).
        else if (id === "injall" || id === "injprompt" || id === "injparams") {
            var p = root.selParams
            if (!p) return
            if (id === "injall") root.injectAll(p)
            else if (id === "injprompt") root.injectPrompt(p)
            else root.injectParams(p)
            root.view = 0
        }
    }

    // The menubar the Plasma session gets in place of the titlebar column;
    // 0-height and invisible in the Hyprland one.
    DeskMenuBar {
        id: menuBar
        // painter's Plasma face is a real QMainWindow with a real QMenuBar
        // (pylib/kdeshell.py), so this one stands down in BOTH sessions and is
        // kept only for its 0-height contribution to the layout above.
        systemBar: true
        anchors { top: parent.top; left: parent.left; right: parent.right }
        // The FULL table, not the titlebar's six: this is a menubar, and it
        // draws nothing here anyway (`systemBar`) — painter's Plasma menubar is
        // a real QMenuBar.
        buttons: root.actions
        menuOrder: root.menuOrder
        onTriggered: (id) => root.tbAction(id)
    }

    Connections {
        target: Titlebar
        function onClicked(id) { root.tbAction(id) }
        function onRclicked(id, x, y) {
            if (id === "stop") root.ctxMenu.open(x, y, [
                { label: "Hard stop", trigger: () => App.cancel() }
            ])
        }
    }

    Connections {
        target: App
        function onBusyChanged() { root.pushButtons() }
        function onStatusChanged() { root.pushButtons() }
        function onFullScreenChanged() { root.pushButtons() }
        function onModeChanged() { root.pushButtons() }
    }

    onIndependentWildcardsChanged: {
        if (root.restored) Prefs.set("wildcard_independent", root.independentWildcards)
    }
    onShowSettingsChanged: pushButtons()
    onInViewChanged: pushButtons()
    onSelOneChanged: pushButtons()
    onShowCompareChanged: {
        pushButtons()
        if (root.restored) Prefs.set("showCompare", root.showCompare)
    }
    onGridColumnsChanged: {
        pushButtons()
        if (root.restored) Prefs.set("gridColumns", root.gridColumns)
    }
    onShowParamsChanged: {
        pushButtons()
        if (root.restored) Prefs.set("showParams", root.showParams)
    }
    onShowPreviewChanged: {
        pushButtons()
        if (root.restored) Prefs.set("showPreview", root.showPreview)
    }
    Component.onCompleted: {
        restoreState()
        pushButtons()
        applyDefaults()
        // The model list arrives after this (the registry scan is one tick
        // later), so the remembered selection is restored when it lands.
        App.selectModelByName(Prefs.get("model") || "")
        // ...and the mode with it, which re-selects its own model when the rows
        // land. It is applied second because it outranks the remembered name.
        App.restoreMode(Prefs.get("mode") || "")
    }

    // The mode changes what the left column is, and (for edit) which graph is
    // built, so it is worth remembering as promptly as the view is.
    Connections {
        target: App
        function onModeChanged() { if (root.restored) saveSoon.restart() }
    }

    // The one context menu, over everything: a prompt box is 64-130px tall and
    // `CtxMenu` clamps into its own root, so a menu parented inside one would be
    // trimmed to a couple of rows. Its coordinates are the scene's, which is
    // what `mapToItem(null, ...)` at the call site hands it.
    readonly property Item ctxMenu: sceneMenu
    // A gallery that gains or loses its first row changes what View and the
    // walk keys can do.
    Connections {
        target: Gallery
        function onCountChanged() { root.pushButtons() }
    }

    CtxMenu {
        id: sceneMenu
        anchors.fill: parent
    }

    // The one dropdown list, for every Picker in the app — same reason as the
    // menu above: a list parented to its own picker is clipped by the left
    // column's Flickable and drawn under the panels that follow it. Below
    // CtxMenu in z, since a right-click menu is raised on top of whatever is
    // already open.
    readonly property Item pickerOverlay: sceneOverlay
    PickerOverlay {
        id: sceneOverlay
        anchors.fill: parent
    }

    // The one tag list, under whichever prompt box is being typed in — same
    // argument again (a prompt box is 64-130px tall), and it sits BELOW the
    // menu and the dropdown in z because both of those are opened deliberately
    // and this one appears on its own.
    readonly property Item tagPopup: sceneTags
    TagPopup {
        id: sceneTags
        anchors.fill: parent
    }

    // ESCAPE LETS GO OF A TEXT BOX. IT DOES NOT STOP ANYTHING. It used to cancel
    // every queued job, which is a destructive action on the key people press to
    // back out of one — and there was no way to leave a text box at all, so the
    // one thing Escape should do was the one thing it could not. Cancelling is
    // the titlebar's `x`, deliberately: a click, not a reflex.
    //
    // The sink is a plain focusable Item. Focus has to LAND somewhere; clearing
    // it without a destination leaves the window with no focus item and the next
    // keystroke going nowhere.
    // Import Image… — the platform's own file dialog, which is Plasma's under
    // Plasma and the portal's under Hyprland. QML's, not QFileDialog's: that
    // one is QtWidgets and the Hyprland roof runs a QGuiApplication.
    function importImage() { importDialog.open() }
    FileDialog {
        id: importDialog
        title: "Import image"
        nameFilters: ["Images (*.png *.jpg *.jpeg *.webp *.bmp)", "All files (*)"]
        onAccepted: {
            var u = "" + importDialog.selectedFile
            if (App.referenceImages) {
                if (App.inputImage) App.addEditImage(u)
                else App.setInputImage(u)
                root.set("useReferences", true)
            }
            else if (App.isEdit) App.addEditImage(u)
            else if (App.isVideo || App.optionalEditImage) App.setInputImage(u)
        }
    }

    Item { id: focusSink; focus: false; activeFocusOnTab: false }
    function releaseFocus() { focusSink.forceActiveFocus() }

    // ONE OWNER PER KEY. Under Plasma these sequences are on the QActions the
    // menubar builds (`shortcut:` in `actions` above) — two things claiming
    // Ctrl+Return in one window is an ambiguous shortcut, and Qt answers an
    // ambiguous shortcut by firing NEITHER. So the QML side stands down there,
    // exactly as the QML menubar and the queue strip do.
    Shortcut {
        sequences: ["Ctrl+Return", "Ctrl+Enter"]
        enabled: !root.plasma
        onActivated: root.submit()
    }
    // A window-level Shortcut sees a key BEFORE any focused item's Keys handler,
    // so this one has to say what Escape means for the whole window — adding it
    // for the text boxes alone silently took Escape away from the dropdown and
    // the context menu, which were closing on it perfectly well. Innermost
    // thing first, exactly as it looks on screen.
    Shortcut {
        sequence: "Escape"
        onActivated: {
            // The completer first: it is the innermost thing on screen, it was
            // never opened deliberately, and Escape over an open tag list has
            // to dismiss the list rather than let go of the box being typed in.
            if (sceneTags.visible) sceneTags.close()
            else if (sceneOverlay.visible) sceneOverlay.close()
            else if (sceneMenu.visible) sceneMenu.close()
            else if (root.showSettings) root.showSettings = false
            else if (root.inView) root.inView = false
            else root.releaseFocus()
        }
    }
    Shortcut { sequence: "Ctrl+R"; enabled: !root.plasma; onActivated: App.rescan() }

    // Return opens the selected output, the way it does in a file manager —
    // and only when nothing else has a claim on the key: not while typing, not
    // with a dropdown or a context menu open, and not when already in View.
    Shortcut {
        sequence: "Return"
        enabled: !root.textFocused && !root.inView && !sceneOverlay.visible
                 && !sceneMenu.visible && root.selOne !== ""
        onActivated: root.enterView("")
    }
    // The paging keys walk outputs only in View, where there is nothing else
    // they could mean. In Browse they still page the grid.
    Shortcut {
        sequence: "PgDown"
        enabled: root.inView && !root.textFocused
        onActivated: root.stepOutput(1)
    }
    Shortcut {
        sequence: "PgUp"
        enabled: root.inView && !root.textFocused
        onActivated: root.stepOutput(-1)
    }

    // Ctrl+V INTO A FRAME WELL.
    //
    // A window-level Shortcut sees a key before the focused item's own handler
    // (see Escape above), so an unconditional Ctrl+V would take paste away from
    // the prompt boxes — the one place in painter where Ctrl+V already meant
    // something. `textFocused` is what keeps that impossible, and it is the ONLY
    // condition: requiring the pointer to be over a well as well (which this
    // was until 2026-08-07) made the shortcut do nothing at all for anyone who
    // pressed Ctrl+V the way people press Ctrl+V — pointer wherever it happened
    // to be — with no message, because a shortcut that is not enabled is not a
    // failure to report. Discoverability beat the tidier rule.
    property string hoveredWell: ""
    readonly property bool textFocused: root.Window.activeFocusItem !== null
                                        && root.Window.activeFocusItem.selectedText !== undefined

    // Which well Ctrl+V means: the one under the pointer if there is one, then
    // the only one on screen, then the empty one — and with both frames set, the
    // first, which is the one a single pasted image is nearly always for.
    function pasteWell() {
        if (hoveredWell !== "") return hoveredWell
        if (App.isEdit || App.optionalEditImage || (App.referenceImages && gen.useReferences)) return "input"
        if (!App.isVideo || gen.still) return ""
        var first = gen.useInputImage, last = gen.useLastFrame
        if (first !== last) return first ? "input" : "last"
        if (!first) return ""                       // text-to-video: no well
        return App.inputImage === "" || App.lastImage !== "" ? "input" : "last"
    }

    function pasteImage() {
        var target = root.pasteWell()
        if (target === "last") return App.pasteLastImage()
        if (target === "editadd") return App.pasteEditImage()
        if (target.indexOf("edit:") === 0) return App.pasteEditImageAt(Number(target.slice(5)))
        if (target === "input") return App.pasteInputImage()
        return false
    }

    Shortcut {
        // Spelled out rather than StandardKey.Paste: the standard key resolves
        // to a set, and a Shortcut given one matched nothing here.
        sequences: ["Ctrl+V", "Shift+Ins"]
        enabled: !root.textFocused && root.pasteWell() !== ""
        onActivated: root.pasteImage()
    }

    // ------------------------------------------------------- injecting params

    // What "inject" means, in one place, for the gallery's menu. An output
    // carries the whole job (a still in its PNG chunk, a clip in its MP4 tag —
    // `outmeta.params_for`), and these are the three useful subsets of it:
    // its words, its numbers, or both. Each hands back a NEW gen object (see
    // `set` above) — mutating in place would change nothing on screen.
    function injectPrompt(p) {
        var g = clone(gen)
        // NegPip's execution metadata has both editor prompts folded into its
        // positive conditioning. New outputs also carry the original boxes;
        // old outputs fall back to the execution values they have always had.
        g.moss_layout = p.moss_layout || ({})
        var words = p.prompt_boxes || p
        if (words.positive !== undefined) g.positive = words.positive
        if (words.negative !== undefined) g.negative = words.negative
        gen = g
    }

    function injectParams(p) {
        App.restoreLoras(p.loras || [])
        root.independentWildcards = p.wildcard_independent === true
        App.restoreWildcardOptions(p.wildcard_options === undefined ? null : p.wildcard_options)
        var g = clone(gen)
        for (var key of ["system_prompt", "krea_sampling", "krea_shift", "reference_megapixels"])
            if (p[key] !== undefined) g[key] = p[key]
        if (App.referenceImages) {
            App.clearEditImages()
            var refs = p.reference_images_local || []
            g.useReferences = p.use_reference_images === true && refs.length > 0
                              && App.restoreInputImage(refs[0])
            if (g.useReferences) App.restoreEditImages(refs.slice(1))
        }
        g.reference_fit = p.reference_fit || "normal"
        g.reference_positive = p.reference_positive !== false
        g.reference_negative = p.reference_negative !== false
        g.reference_phase = p.reference_phase || "early"
        Object.assign(g, referenceRange(p))
        g.slg_single_layers = p.slg_single_layers !== undefined ? p.slg_single_layers : "22"
        g.slg_start_percent = p.slg_start_percent !== undefined ? p.slg_start_percent : 0
        g.slg_end_percent = p.slg_end_percent !== undefined ? p.slg_end_percent : 1
        g.moss_turbo_strength = p.moss_turbo_strength !== undefined ? p.moss_turbo_strength : 1.0
        if (p.steps !== undefined) g.steps = p.steps
        if (p.cfg !== undefined) g.cfg = p.cfg
        if (p.denoise !== undefined) g.denoise = p.denoise
        if (p.sampler_name !== undefined) g.sampler_name = p.sampler_name
        if (p.scheduler !== undefined) g.scheduler = p.scheduler
        if (p.batch_size !== undefined) g.batch_size = p.batch_size
        // The seed is a parameter, and reusing one is the whole point of
        // reusing an image's numbers — so it also stops being random.
        if (p.seed !== undefined) { g.seed = p.seed; g.randomSeed = false }
        // New outputs retain the requested controls; older outputs recover a
        // compact equivalent only when it produces the same pixel dimensions.
        restoreSize(g, p)
        if (p.toggles) {
            g.negpip = p.toggles.negpip === true
            g.modelSampling = p.toggles.model_sampling === true
        }
        if (p.model_sampling) {
            g.ms = clone(g.ms)
            for (var k in p.model_sampling) g.ms[k] = p.model_sampling[k]
        }
        // A CLIP's settings are a different set, not a subset: seconds and a
        // frame rate instead of a batch, a pixel budget instead of a size, and
        // the two frame slots. `megapixels` is taken from the job rather than
        // backed out of width/height above — an image-to-video clip has no
        // width and height of its own, the dropped frame's budget IS the size.
        if (p.kind === "still") {
            if (p.megapixels > 0) g.megapixels = p.megapixels
            g.still = true
        } else if (p.kind === "video") g.still = false
        if (p.kind === "video") {
            if (p.duration !== undefined) g.duration = p.duration
            if (p.fps !== undefined) g.fps = p.fps
            if (p.megapixels > 0) g.megapixels = p.megapixels
            // The frames are part of the job, so they come back with it — and a
            // toggle whose picture has since moved comes back OFF rather than
            // arming a generate that could only refuse (docs/DESIGN.md §10).
            g.useInputImage = p.use_input_image === true
                              && App.restoreInputImage(p.input_image_local || "")
            g.useLastFrame = p.use_last_frame === true
                             && App.restoreLastImage(p.last_image_local || "")
        }
        gen = g
        recomputeDims()
    }

    function injectAll(p) { injectPrompt(p); injectParams(p) }

    // ------------------------------------------------------------ remembering

    // The window comes back the way it was left: size, which view, where the
    // divider sits, what was typed, and the numbers. Panels remember their own
    // collapsed state (Panel.qml, `persistKey`). Written on change, debounced,
    // because `gen` changes on every keystroke.
    property bool restored: false
    // Keep the startup snapshot separate from debounced saves while model
    // discovery is pending; consume it once the first model has choices.
    property bool lorasRestored: false
    property var startupLoras: []

    function saveState() {
        if (!restored) return          // never persist the pre-restore defaults
        Prefs.set("win.width", root.width)
        Prefs.set("win.height", root.height)
        Prefs.set("view", root.view)
        Prefs.set("splitRatio", root.splitRatio)
        Prefs.set("gen", JSON.stringify(root.gen))
        // Keep the current preset's entry in the per-model store level with the
        // live `gen` before persisting the whole map, so each preset's settings
        // come back across a relaunch (see genByModel / applyDefaults above).
        if (root.defaultsFor) root.genByModel[root.defaultsFor] = snapshotGen()
        Prefs.set("genByModel", JSON.stringify(root.genByModel))
        if (App.selectedName !== "") {
            Prefs.set("model", App.selectedName)
            Prefs.set("mode", App.mode)
        }
        Prefs.set("inputImage", App.inputImage)
        Prefs.set("editExtra", JSON.stringify(App.editExtraImages))
        Prefs.set("lastImage", App.lastImage)
        Prefs.set("lastSeed", App.lastSeed)
        if (root.lorasRestored) Prefs.set("loras", JSON.stringify(App.lorasSnapshot()))
    }

    Timer {
        id: saveSoon
        interval: 700
        onTriggered: root.saveState()
    }
    Connections {
        target: App
        function onInputImageChanged() { if (root.restored) saveSoon.restart() }
        function onEditExtraChanged() { if (root.restored) saveSoon.restart() }
    }
    Connections {
        target: Loras
        function onStackChanged() { if (root.restored) saveSoon.restart() }
    }
    onGenChanged: if (root.restored) saveSoon.restart()
    onViewChanged: { pushButtons(); if (root.restored) saveSoon.restart() }
    onWidthChanged: if (root.restored) saveSoon.restart()
    onHeightChanged: if (root.restored) saveSoon.restart()

    // A setting changed right before closing (typical of video: tweak, hit
    // generate, close while the long job runs) must not lose the 700ms
    // debounce window — flush immediately rather than waiting for a timer
    // that the process may not live to see fire.
    //
    // `onClosing` is a WINDOW signal and this is an Item, so it is reached
    // through the window this tree happens to be in — which under Plasma is the
    // QQuickWidget's, closed with the QMainWindow around it. Destruction is the
    // backstop that covers both roofs whatever the compositor does.
    function flushState() {
        if (saveSoon.running) { saveSoon.stop(); root.saveState() }
    }
    Connections {
        target: root.Window.window
        ignoreUnknownSignals: true
        function onClosing() { root.flushState() }
    }
    Component.onDestruction: root.flushState()

    // The remembered window size is the WINDOW's business, not this Item's:
    // under Hyprland Main.qml owns the Window and under Plasma the QMainWindow
    // does (main.py). Assigning root.width here would fight the anchors that
    // fill either one.
    signal requestResize(int w, int h)

    function restoreState() {
        try { root.startupLoras = JSON.parse(Prefs.get("loras") || "[]") }
        catch (e) { root.startupLoras = [] }
        var w = Prefs.get("win.width"), h = Prefs.get("win.height")
        if (w > 0 && h > 0) root.requestResize(w, h)
        var v = Prefs.get("view"); if (v === 0 || v === 1) root.view = v
        root.independentWildcards = Prefs.get("wildcard_independent") === true
        root.showPreview = Prefs.get("showPreview") === true
        // Default ON: a stored `false` is the only thing that puts the column
        // away, so a fresh profile gets the controls rather than a blank window.
        root.showParams = Prefs.get("showParams") !== false
        root.showCompare = Prefs.get("showCompare") !== false
        var gc = Prefs.get("gridColumns")
        if (gc >= 0 && gc <= 6) root.gridColumns = gc
        var r = Prefs.get("splitRatio")
        if (r > 0 && r < 1) {
            // The panes swapped sides on 2026-08-05; a ratio saved before that
            // describes the other pane. Flip it once, and record that it was.
            root.splitRatio = Prefs.get("splitSwapped") === true ? r : (1 - r)
        }
        Prefs.set("splitSwapped", true)
        // Each preset's remembered settings (the per-model store). Restored
        // before `gen`, so a switch to another preset in this session lands on
        // what it was last left at rather than a family default.
        var gbm = Prefs.get("genByModel")
        if (gbm) {
            try { root.genByModel = JSON.parse(gbm) }
            catch (e) { /* a corrupt map just leaves every preset at its default */ }
        }
        var raw = Prefs.get("gen")
        if (raw) {
            try {
                var saved = JSON.parse(raw)
                var g = clone(gen)
                for (var k in saved) if (g[k] !== undefined) g[k] = saved[k]
                gen = g
            } catch (e) {
                // A corrupt prefs file must not cost him the app; defaults stand.
            }
        }
        // The model whose defaults are already reflected in the restored `gen`.
        // Without this, the startup selection fires modelChanged and applyDefaults
        // overwrites everything that was just restored.
        root.defaultsFor = Prefs.get("model") || ""
        // The dropped first frame comes back too, quietly: a file that has since
        // moved just leaves the well empty.
        App.restoreInputImage(Prefs.get("inputImage") || "")
        try { App.restoreEditImages(JSON.parse(Prefs.get("editExtra") || "[]")) }
        catch (e) { /* a corrupt list just leaves the extras empty */ }
        App.restoreLastImage(Prefs.get("lastImage") || "")
        var ls = Prefs.get("lastSeed"); if (ls !== undefined && ls !== null) App.restoreLastSeed(ls)
        materializeSeedPolicy()
        root.restored = true
    }
}
