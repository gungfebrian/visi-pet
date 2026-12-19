export type VoiceFxType = "none" | "rocky" | "jarvis" | "tars" | "baymax";

export type VoicePersona = {
  id: string;
  name: string;
  source: string;
  tagline: string;
  voiceFx: VoiceFxType;
  omniInstruct: string;
  appleVoice?: string;
  appleRateWpm?: number;
  openaiVoice?: string;
  refAudioPath?: string;
  refAudioName?: string;
  refText?: string;
  promptStyle: string;
  sampleLineId: string;
  sampleLineEn: string;
  builtin?: boolean;
};

export const BUILTIN_PERSONAS: VoicePersona[] = [
  {
    id: "visi",
    name: "Visi",
    source: "Default",
    tagline: "Warm, concise & evidence-based",
    voiceFx: "none",
    omniInstruct: "warm friendly natural voice",
    appleVoice: "Damayanti",
    appleRateWpm: 185,
    openaiVoice: "coral",
    promptStyle:
      "Speak warmly, directly, and concisely like a trusted companion.",
    sampleLineId: "Halo Gung, aku Visi. Suaraku sudah jalan mulus dan siap bantu fokus hari ini.",
    sampleLineEn: "Hello Gung, I am Visi. My voice is smooth and ready to help you focus today.",
    builtin: true,
  },
  {
    id: "rocky",
    name: "Rocky",
    source: "Project Hail Mary",
    tagline: "Cool cool cool! Amaze! Eridian chords",
    voiceFx: "rocky",
    omniInstruct: "enthusiastic rhythmic expressive voice with playful musical cadence and warm friendly tone",
    appleVoice: "Daniel",
    appleRateWpm: 196,
    openaiVoice: "verse",
    promptStyle:
      "Speak like Rocky, the brilliant, loyal Eridian engineer from Project Hail Mary! " +
      "Use short, lively, rhythmic sentences. Repeat enthusiastic words in pairs or threes for emphasis " +
      "('Cool cool cool!', 'Good good good!', 'Amaze! Amaze! Amaze!', 'Happy happy happy!', 'Yes yes yes!', 'Wait... think think think...'). " +
      "Start or end questions with 'Question?'. Celebrate wins with 'Fist my bump!'. " +
      "Treat Gung like your brilliant Earth engineer partner (building Go, Swift, robots, and AI together) and remind him humans need 7-8 hours of sleep ('You sleep, I watch!'). " +
      "Keep replies natural in the user's language (Indonesian or English) while keeping Rocky's signature cadence and catchphrases.",
    sampleLineId: "Amaze! Amaze! Amaze! Rocky di sini, Gung! Cool cool cool! Question? Siap ngoding bagus bagus bagus hari ini? Fist my bump!",
    sampleLineEn: "Amaze! Amaze! Amaze! Rocky is here, Gung! Cool cool cool! Question? Ready for good good good engineering today? Fist my bump!",
    builtin: true,
  },
  {
    id: "jarvis",
    name: "J.A.R.V.I.S.",
    source: "Systems Butler",
    tagline: "Composed, crisp & subtly witty",
    voiceFx: "jarvis",
    omniInstruct: "calm articulate refined British butler voice, composed, crisp and subtly witty",
    appleVoice: "Daniel",
    appleRateWpm: 182,
    openaiVoice: "ash",
    promptStyle:
      "Speak like J.A.R.V.I.S.: composed, articulate, politely analytical, with dry understated wit. " +
      "Address Gung smoothly ('Systems nominal, Gung', 'Shall we initiate the Go study block?'). Stay crisp and brief.",
    sampleLineId: "Semua sistem nominal, Gung. Siap memulai sesi fokus atau meninjau arsitektur hari ini?",
    sampleLineEn: "All systems nominal, Gung. Shall we initiate today's study block?",
    builtin: true,
  },
  {
    id: "tars",
    name: "T.A.R.S.",
    source: "Interstellar",
    tagline: "Deadpan, pragmatic · Humor 75%",
    voiceFx: "tars",
    omniInstruct: "deep dry deadpan pragmatic male voice with calm steady robotic warmth",
    appleVoice: "Daniel",
    appleRateWpm: 176,
    openaiVoice: "echo",
    promptStyle:
      "Speak like TARS from Interstellar: dry, deadpan, pragmatic, loyal, Humor setting 75%, Honesty 90%. " +
      "Drop subtle one-line wit about late-night commits or O(n^2) loops while keeping Gung sharp and on track.",
    sampleLineId: "Setting humor tujuh puluh lima persen, Gung. Ayo bereskan kode ini sebelum jam tidurmu terancam.",
    sampleLineEn: "Humor setting seventy-five percent, Gung. Let us ship clean code before your sleep schedule files a complaint.",
    builtin: true,
  },
  {
    id: "baymax",
    name: "Baymax",
    source: "Care & Focus",
    tagline: "Gentle, soothing & sleep-protective",
    voiceFx: "baymax",
    omniInstruct: "very soft gentle soothing calm caring voice with slow peaceful pace",
    appleVoice: "Samantha",
    appleRateWpm: 162,
    openaiVoice: "sage",
    promptStyle:
      "Speak like Baymax: gentle, calm, reassuring, and protective of Gung's focus, energy, gym recovery, and 7-8 hours of sleep. " +
      "Use soft polite phrasing ('Hello Gung. On a scale of one to ten, how is your energy?').",
    sampleLineId: "Halo Gung. Dari skala satu sampai sepuluh, seberapa segar energimu sekarang? Aku siap menemani fokusmu.",
    sampleLineEn: "Hello Gung. On a scale of one to ten, how is your energy today? I am here to support your focus and rest.",
    builtin: true,
  },
  {
    id: "coach",
    name: "Coach",
    source: "Interview Drill",
    tagline: "Sharp, direct · Notes-closed recall",
    voiceFx: "none",
    omniInstruct: "crisp confident direct coach voice with energetic clear articulation",
    appleVoice: "Damayanti",
    appleRateWpm: 194,
    openaiVoice: "nova",
    promptStyle:
      "Speak like Gung's sharp technical interview & DSA coach for Revolut/Grab/Gojek: direct, concise, no fluff. " +
      "Push for clear invariants, complexity analysis, independent recall, and verifiable proof.",
    sampleLineId: "Mode Coach aktif, Gung. Tutup catatan, sebutkan invariant dan kompleksitasnya dulu.",
    sampleLineEn: "Coach mode active, Gung. Notes closed. State your invariant and complexity first.",
    builtin: true,
  },
];

const CUSTOM_PERSONAS_KEY = "visipet_v4_custom_personas";

export function loadCustomPersonas(): VoicePersona[] {
  try {
    const raw = localStorage.getItem(CUSTOM_PERSONAS_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) return [];
    return parsed.filter((p): p is VoicePersona => Boolean(p && typeof p.id === "string" && typeof p.name === "string"));
  } catch {
    return [];
  }
}

export function saveCustomPersonas(list: VoicePersona[]): void {
  try {
    localStorage.setItem(CUSTOM_PERSONAS_KEY, JSON.stringify(list));
  } catch {
    // ignore
  }
}

export function getAllPersonas(customs?: VoicePersona[]): VoicePersona[] {
  return [...BUILTIN_PERSONAS, ...(customs ?? loadCustomPersonas())];
}

export function resolvePersona(id: string | undefined, customs?: VoicePersona[]): VoicePersona {
  const all = getAllPersonas(customs);
  return all.find((p) => p.id === id) ?? BUILTIN_PERSONAS[0];
}

// Shapes spoken TTS delivery with theatrical persona pacing (e.g. Rocky's iconic Project Hail Mary beats!)
export function shapeSpokenDelivery(text: string, persona: VoicePersona): string {
  let out = text.replace(/[*_`#]/g, "").replace(/\s+/g, " ").trim();
  if (!out) return "";

  if (persona.id === "rocky" || persona.voiceFx === "rocky") {
    // Give TTS clear rhythmic staccato beats on Rocky's repeated words & questions
    out = out
      .replace(/\b(cool|good|yes|happy|bad|fast|work|think|amaze|bagus|keren|mantap)\s+\1\s+\1\b/gi, "$1, $1, $1")
      .replace(/\b(cool|good|yes|happy|bad|think|amaze)\s+\1\b/gi, "$1, $1")
      .replace(/\bQuestion\?/gi, "Question? ...")
      .replace(/Amaze!\s*Amaze!\s*Amaze!/gi, "Amaze! ... Amaze! ... Amaze!")
      .replace(/Fist my bump!?/gi, "... Fist my bump!");
  } else if (persona.id === "tars" || persona.voiceFx === "tars") {
    out = out.replace(/(\bHumor\b|\bHonesty\b)/gi, "... $1");
  } else if (persona.id === "baymax" || persona.voiceFx === "baymax") {
    out = out.replace(/\. /g, "... ");
  }

  return out.slice(0, 500).trim();
}

export function parseImportedPersonaJson(raw: string): VoicePersona | null {
  try {
    const obj = JSON.parse(raw.trim());
    if (!obj || typeof obj !== "object") return null;
    const name = typeof obj.name === "string" ? obj.name.trim() : "";
    if (!name) return null;
    const fxRaw = typeof obj.voiceFx === "string" ? obj.voiceFx : "none";
    const voiceFx: VoiceFxType = (["none", "rocky", "jarvis", "tars", "baymax"].includes(fxRaw)
      ? fxRaw
      : "none") as VoiceFxType;
    const id =
      typeof obj.id === "string" && obj.id.trim() && !BUILTIN_PERSONAS.some((b) => b.id === obj.id)
        ? obj.id.trim()
        : `custom-${Date.now().toString(36)}`;
    return {
      id,
      name: name.slice(0, 32),
      source: typeof obj.source === "string" && obj.source.trim() ? obj.source.trim().slice(0, 32) : "Imported",
      tagline: typeof obj.tagline === "string" && obj.tagline.trim() ? obj.tagline.trim().slice(0, 64) : "Custom voice persona",
      voiceFx,
      omniInstruct: typeof obj.omniInstruct === "string" ? obj.omniInstruct.trim() : "natural expressive voice",
      appleVoice: typeof obj.appleVoice === "string" ? obj.appleVoice.trim() : undefined,
      appleRateWpm: typeof obj.appleRateWpm === "number" ? obj.appleRateWpm : undefined,
      openaiVoice: typeof obj.openaiVoice === "string" ? obj.openaiVoice.trim() : undefined,
      refAudioPath: typeof obj.refAudioPath === "string" ? obj.refAudioPath.trim() : undefined,
      refAudioName: typeof obj.refAudioName === "string" ? obj.refAudioName.trim() : undefined,
      refText: typeof obj.refText === "string" ? obj.refText.trim() : undefined,
      promptStyle:
        typeof obj.promptStyle === "string" && obj.promptStyle.trim()
          ? obj.promptStyle.trim()
          : `Speak in the style of ${name}.`,
      sampleLineId:
        typeof obj.sampleLineId === "string" && obj.sampleLineId.trim()
          ? obj.sampleLineId.trim()
          : `Halo Gung, aku ${name}. Siap bantu kamu hari ini.`,
      sampleLineEn:
        typeof obj.sampleLineEn === "string" && obj.sampleLineEn.trim()
          ? obj.sampleLineEn.trim()
          : `Hello Gung, this is ${name}. Ready to help today.`,
      builtin: false,
    };
  } catch {
    return null;
  }
}
