import { useState } from "react";
import { invokeHost, postHost } from "./llm";
import {
  getAllPersonas,
  parseImportedPersonaJson,
  type VoiceFxType,
  type VoicePersona,
} from "./personas";

type Props = {
  activeId: string;
  customPersonas: VoicePersona[];
  onSelect: (persona: VoicePersona) => void;
  onSaveCustom: (nextList: VoicePersona[], selectId?: string) => void;
  onPreview: (persona: VoicePersona) => void;
};

const FX_OPTIONS: { id: VoiceFxType; label: string }[] = [
  { id: "none", label: "Clean" },
  { id: "rocky-clone", label: "Rocky Chime" },
  { id: "rocky", label: "Eridian Full" },
  { id: "jarvis", label: "Butler" },
  { id: "tars", label: "Comms" },
  { id: "baymax", label: "Soft" },
];

export function VoicePersonaDrawer({
  activeId,
  customPersonas,
  onSelect,
  onSaveCustom,
  onPreview,
}: Props) {
  // Unimportant tier: collapsed by default so Voice settings stay ultra-minimal!
  const [open, setOpen] = useState(false);
  const [showCustom, setShowCustom] = useState(false);
  const [showJsonImport, setShowJsonImport] = useState(false);
  const [copied, setCopied] = useState(false);
  const [importError, setImportError] = useState("");

  // Custom persona builder draft
  const [draftName, setDraftName] = useState("");
  const [draftStyle, setDraftStyle] = useState("");
  const [draftInstruct, setDraftInstruct] = useState("expressive warm natural voice");
  const [draftFx, setDraftFx] = useState<VoiceFxType>("none");
  const [draftRefPath, setDraftRefPath] = useState("");
  const [draftRefName, setDraftRefName] = useState("");
  const [draftRefText, setDraftRefText] = useState("");
  const [jsonInput, setJsonInput] = useState("");

  const all = getAllPersonas(customPersonas);
  const active = all.find((p) => p.id === activeId) ?? all[0];

  async function pickAudioSample() {
    const res = await invokeHost<{ ok?: boolean; path?: string; name?: string; error?: string }>({
      type: "pickVoiceAudio",
    });
    if (res?.ok && res.path) {
      setDraftRefPath(res.path);
      setDraftRefName(res.name || "audio.wav");
    }
  }

  function saveDraft() {
    const name = draftName.trim();
    if (!name) return;
    const created: VoicePersona = {
      id: `custom-${Date.now().toString(36)}`,
      name: name.slice(0, 32),
      source: draftRefPath ? "Cloned Voice" : "Custom",
      tagline: draftStyle.trim().slice(0, 56) || "Custom personality & voice",
      voiceFx: draftFx,
      omniInstruct: draftInstruct.trim() || "natural expressive voice",
      refAudioPath: draftRefPath || undefined,
      refAudioName: draftRefName || undefined,
      refText: draftRefText.trim() || undefined,
      promptStyle: draftStyle.trim() || `Speak with the personality and cadence of ${name}.`,
      sampleLineId: `Halo Gung, aku ${name}. Suaraku sudah aktif sekarang.`,
      sampleLineEn: `Hello Gung, this is ${name}. My voice is active now.`,
      builtin: false,
    };
    const next = [...customPersonas, created];
    onSaveCustom(next, created.id);
    setDraftName("");
    setDraftStyle("");
    setDraftRefPath("");
    setDraftRefName("");
    setDraftRefText("");
    setShowCustom(false);
    onPreview(created);
  }

  function handleJsonImport() {
    const parsed = parseImportedPersonaJson(jsonInput);
    if (!parsed) {
      setImportError("JSON tidak valid (minimal butuh field \"name\").");
      return;
    }
    setImportError("");
    const next = [...customPersonas.filter((p) => p.id !== parsed.id), parsed];
    onSaveCustom(next, parsed.id);
    setJsonInput("");
    setShowJsonImport(false);
    onPreview(parsed);
  }

  function exportActiveJson() {
    const payload = JSON.stringify(
      {
        name: active.name,
        source: active.source,
        tagline: active.tagline,
        voiceFx: active.voiceFx,
        omniInstruct: active.omniInstruct,
        promptStyle: active.promptStyle,
        sampleLineId: active.sampleLineId,
        sampleLineEn: active.sampleLineEn,
      },
      null,
      2,
    );
    postHost({ type: "copyText", text: payload });
    setCopied(true);
    window.setTimeout(() => setCopied(false), 1400);
  }

  return (
    <div className="persona-disclosure">
      <button
        type="button"
        className="persona-summary"
        onClick={() => setOpen((v) => !v)}
        aria-expanded={open}
      >
        <span className="persona-summary-left">
          <span className="persona-kicker">Persona & Style</span>
          <span className="meta-pill">{active.name}</span>
        </span>
        <svg
          width="13"
          height="13"
          viewBox="0 0 24 24"
          fill="none"
          stroke="currentColor"
          strokeWidth="1.9"
          strokeLinecap="round"
          strokeLinejoin="round"
          className={`persona-chev ${open ? "open" : ""}`}
        >
          <path d="M6 9l6 6 6-6" />
        </svg>
      </button>

      {open && (
        <div className="persona-drawer">
          <div className="pill-wrap">
            {all.map((p) => (
              <button
                key={p.id}
                type="button"
                className={`gpill sm ${active.id === p.id ? "active" : ""}`}
                onClick={() => onSelect(p)}
              >
                {p.name}
              </button>
            ))}
          </div>

          <div className="persona-meta-row">
            <span className="well-meta">
              {active.source} · {active.tagline}
              {active.refAudioName ? ` · Ref: ${active.refAudioName}` : ""}
            </span>
            {!active.builtin && (
              <button
                type="button"
                className="micro-btn danger-hover"
                title="Delete custom persona"
                onClick={() => {
                  const next = customPersonas.filter((p) => p.id !== active.id);
                  onSaveCustom(next, "visi");
                }}
              >
                ×
              </button>
            )}
          </div>

          <div className="link-row">
            <button
              type="button"
              className={`gpill sm ${showCustom ? "active" : ""}`}
              onClick={() => {
                setShowCustom((v) => !v);
                setShowJsonImport(false);
              }}
            >
              + Custom Voice
            </button>
            <button
              type="button"
              className={`gpill sm ${showJsonImport ? "active" : ""}`}
              onClick={() => {
                setShowJsonImport((v) => !v);
                setShowCustom(false);
              }}
            >
              Import JSON
            </button>
            <button type="button" className="gpill sm" onClick={exportActiveJson}>
              {copied ? "Copied" : "Export"}
            </button>
          </div>

          {showCustom && (
            <div className="persona-builder">
              <div className="field">
                <label>Name</label>
                <input
                  type="text"
                  value={draftName}
                  onChange={(e) => setDraftName(e.target.value)}
                  placeholder="e.g. Rocky ID, Friday, Sensei..."
                />
              </div>
              <div className="field">
                <label>Speaking personality & catchphrases</label>
                <textarea
                  className="persona-textarea"
                  rows={2}
                  value={draftStyle}
                  onChange={(e) => setDraftStyle(e.target.value)}
                  placeholder="e.g. Repeat excited words like cool cool cool! Start questions with Question?"
                />
              </div>
              <div className="field">
                <label>Acoustic FX</label>
                <div className="pill-wrap">
                  {FX_OPTIONS.map((fx) => (
                    <button
                      key={fx.id}
                      type="button"
                      className={`gpill sm ${draftFx === fx.id ? "active" : ""}`}
                      onClick={() => setDraftFx(fx.id)}
                    >
                      {fx.label}
                    </button>
                  ))}
                </div>
              </div>
              <div className="field">
                <label>OmniVoice style / audio clone (optional)</label>
                <input
                  type="text"
                  value={draftInstruct}
                  onChange={(e) => setDraftInstruct(e.target.value)}
                  placeholder="warm enthusiastic voice"
                />
                <div className="link-row" style={{ marginTop: 4 }}>
                  <button type="button" className="gpill sm" onClick={pickAudioSample}>
                    {draftRefName ? `Audio: ${draftRefName}` : "Import Audio (.wav/.mp3)"}
                  </button>
                  {draftRefPath && (
                    <button
                      type="button"
                      className="gpill sm"
                      onClick={() => {
                        setDraftRefPath("");
                        setDraftRefName("");
                      }}
                    >
                      Clear
                    </button>
                  )}
                </div>
                {draftRefPath && (
                  <input
                    type="text"
                    style={{ marginTop: 4 }}
                    value={draftRefText}
                    onChange={(e) => setDraftRefText(e.target.value)}
                    placeholder="Optional transcript of imported audio clip..."
                  />
                )}
              </div>
              <button
                type="button"
                className="gpill sm emerald"
                disabled={!draftName.trim()}
                onClick={saveDraft}
              >
                Save Persona
              </button>
            </div>
          )}

          {showJsonImport && (
            <div className="persona-builder">
              <div className="field">
                <label>Paste Persona JSON</label>
                <textarea
                  className="persona-textarea"
                  rows={3}
                  value={jsonInput}
                  onChange={(e) => setJsonInput(e.target.value)}
                  placeholder='{"name":"Rocky","voiceFx":"rocky","promptStyle":"Cool cool cool! Amaze!"}'
                />
              </div>
              {importError && <span className="well-meta">{importError}</span>}
              <button
                type="button"
                className="gpill sm emerald"
                disabled={!jsonInput.trim()}
                onClick={handleJsonImport}
              >
                Import Persona
              </button>
            </div>
          )}
        </div>
      )}
    </div>
  );
}
