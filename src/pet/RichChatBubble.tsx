import { useState, type ReactNode } from "react";
import { ExternalLink, Flame, GitCommitHorizontal } from "lucide-react";
import { BrandIcon } from "./BrandAssets";
import { postHost } from "./llm";

type GitHubDay = { date: string; count: number };
type GitHubRecentItem = {
  repo: string;
  url?: string;
  message?: string;
  pushedAt?: string;
  lang?: string;
};
type GitHubCardData = {
  username: string;
  name?: string;
  profileUrl?: string;
  todayCommits: number;
  weekCommits: number;
  streakDays: number;
  totalYear: number;
  last35?: GitHubDay[];
  last14?: GitHubDay[];
  recent?: GitHubRecentItem[];
};

type ParsedCard =
  | { kind: "github"; data: GitHubCardData }
  | { kind: "map"; query: string; label: string; googleUrl: string; appleUrl: string }
  | { kind: "youtube"; videoId: string; title: string; url: string; thumbUrl: string }
  | { kind: "image"; alt: string; url: string }
  | { kind: "link"; label: string; url: string; domain: string };

function extractYouTubeId(urlStr: string): string | null {
  try {
    const u = new URL(urlStr);
    const host = u.hostname.replace(/^www\./, "").toLowerCase();
    if (host === "youtu.be") {
      const id = u.pathname.replace(/^\//, "").split("/")[0];
      return /^[a-zA-Z0-9_-]{11}$/.test(id) ? id : null;
    }
    if (host === "youtube.com" || host === "m.youtube.com") {
      const v = u.searchParams.get("v");
      if (v && /^[a-zA-Z0-9_-]{11}$/.test(v)) return v;
      const m = u.pathname.match(/^\/(?:shorts|embed|live)\/([a-zA-Z0-9_-]{11})/);
      if (m) return m[1];
    }
  } catch {
    // ignore
  }
  return null;
}

function safeHttpsUrl(raw: string): string | null {
  try {
    const u = new URL(raw.trim());
    if (u.protocol === "https:" || (u.protocol === "http:" && (u.hostname === "127.0.0.1" || u.hostname === "localhost"))) {
      return u.toString();
    }
  } catch {
    // ignore invalid URL
  }
  return null;
}

function domainOf(url: string): string {
  try {
    return new URL(url).hostname.replace(/^www\./, "");
  } catch {
    return "link";
  }
}

function makeMapCard(query: string, customGoogleUrl?: string): ParsedCard {
  const clean = query.trim();
  const enc = encodeURIComponent(clean);
  return {
    kind: "map",
    query: clean,
    label: clean,
    googleUrl: customGoogleUrl || `https://www.google.com/maps/search/?api=1&query=${enc}`,
    appleUrl: `https://maps.apple.com/?q=${enc}`,
  };
}

function parseRichCards(raw: string): { cleanText: string; cards: ParsedCard[] } {
  const cards: ParsedCard[] = [];
  const seenUrls = new Set<string>();
  let text = raw.replace(/<plugin-card[^>]*>[\s\S]*?<\/plugin-card>/gi, "").trim();

  // 0. Explicit ```github-card ... ``` structured card block (parsed first so embedded URLs don't become duplicate link cards)
  text = text.replace(/```github-card\s*\n([\s\S]*?)```/gi, (full, body: string) => {
    try {
      const parsed = JSON.parse(body.trim()) as Partial<GitHubCardData>;
      if (parsed && typeof parsed.username === "string" && parsed.username.length > 0) {
        cards.push({
          kind: "github",
          data: {
            username: parsed.username,
            name: typeof parsed.name === "string" ? parsed.name : undefined,
            profileUrl: typeof parsed.profileUrl === "string" ? parsed.profileUrl : `https://github.com/${parsed.username}`,
            todayCommits: Number(parsed.todayCommits ?? 0),
            weekCommits: Number(parsed.weekCommits ?? 0),
            streakDays: Number(parsed.streakDays ?? 0),
            totalYear: Number(parsed.totalYear ?? 0),
            last35: Array.isArray(parsed.last35) ? parsed.last35 : undefined,
            last14: Array.isArray(parsed.last14) ? parsed.last14 : undefined,
            recent: Array.isArray(parsed.recent) ? parsed.recent : undefined,
          },
        });
        return "";
      }
    } catch {
      // keep raw block if invalid JSON
    }
    return full;
  });

  // 1. Explicit [[map:Place Name]] tag
  text = text.replace(/\[\[map:([^\]]+)\]\]/gi, (_, place: string) => {
    const clean = place.trim();
    if (clean && !seenUrls.has(`map:${clean.toLowerCase()}`)) {
      seenUrls.add(`map:${clean.toLowerCase()}`);
      cards.push(makeMapCard(clean));
    }
    return "";
  });

  // 2. Markdown images ![alt](https://...)
  text = text.replace(/!\[([^\]]*)\]\((https?:\/\/[^\s)]+)\)/g, (full, alt: string, url: string) => {
    const safe = safeHttpsUrl(url);
    if (!safe) return full;
    if (!seenUrls.has(safe)) {
      seenUrls.add(safe);
      cards.push({ kind: "image", alt: alt.trim() || "Preview", url: safe });
    }
    return "";
  });

  // 3. Markdown links [label](https://...) — upgrade Maps & YouTube URLs to rich interactive cards!
  text = text.replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g, (full, label: string, url: string) => {
    const safe = safeHttpsUrl(url);
    if (!safe) return full;
    if (!seenUrls.has(safe)) {
      seenUrls.add(safe);
      const low = safe.toLowerCase();
      const ytId = extractYouTubeId(safe);
      if (ytId) {
        cards.push({
          kind: "youtube",
          videoId: ytId,
          title: label.trim() || "YouTube Video",
          url: safe,
          thumbUrl: `https://i.ytimg.com/vi/${ytId}/hqdefault.jpg`,
        });
      } else if (low.includes("google.com/maps") || low.includes("maps.google.com") || low.includes("maps.apple.com")) {
        cards.push(makeMapCard(label.trim() || "Location", safe));
      } else {
        cards.push({ kind: "link", label: label.trim() || domainOf(safe), url: safe, domain: domainOf(safe) });
      }
    }
    return label.trim();
  });

  // 4. Bare https:// URLs in text
  const bareUrlRe = /\b(https:\/\/[^\s<>()[\]"']+)/g;
  let m: RegExpExecArray | null;
  while ((m = bareUrlRe.exec(text)) !== null) {
    const trimmed = m[1].replace(/[.,!?;:]+$/, "");
    const safe = safeHttpsUrl(trimmed);
    if (!safe || seenUrls.has(safe)) continue;
    seenUrls.add(safe);
    const low = safe.toLowerCase();
    const ytId = extractYouTubeId(safe);
    if (ytId) {
      cards.push({
        kind: "youtube",
        videoId: ytId,
        title: "Watch on YouTube",
        url: safe,
        thumbUrl: `https://i.ytimg.com/vi/${ytId}/hqdefault.jpg`,
      });
    } else if (/\.(png|jpe?g|webp|gif)(\?.*)?$/i.test(low)) {
      cards.push({ kind: "image", alt: "Image", url: safe });
    } else if (low.includes("google.com/maps") || low.includes("maps.google.com") || low.includes("maps.apple.com")) {
      const qParam = (() => {
        try {
          const u = new URL(safe);
          return u.searchParams.get("query") || u.searchParams.get("q") || "Open Map";
        } catch {
          return "Open Map";
        }
      })();
      cards.push(makeMapCard(qParam, safe));
    } else {
      cards.push({ kind: "link", label: domainOf(safe), url: safe, domain: domainOf(safe) });
    }
  }

  return {
    cleanText: text.replace(/\n{3,}/g, "\n\n").trim(),
    cards: cards.slice(0, 6),
  };
}

function renderInlineMarkdown(line: string, keyPrefix: string): ReactNode[] {
  const parts: ReactNode[] = [];
  const tokenRe = /(\*\*[^*]+\*\*|`[^`]+`|\*[^*]+\*)/g;
  let last = 0;
  let match: RegExpExecArray | null;
  let idx = 0;
  while ((match = tokenRe.exec(line)) !== null) {
    if (match.index > last) {
      parts.push(line.slice(last, match.index));
    }
    const tok = match[0];
    if (tok.startsWith("**") && tok.endsWith("**")) {
      parts.push(<strong key={`${keyPrefix}-b-${idx++}`}>{tok.slice(2, -2)}</strong>);
    } else if (tok.startsWith("`") && tok.endsWith("`")) {
      parts.push(<code key={`${keyPrefix}-c-${idx++}`} className="rich-inline-code">{tok.slice(1, -1)}</code>);
    } else if (tok.startsWith("*") && tok.endsWith("*")) {
      parts.push(<em key={`${keyPrefix}-i-${idx++}`}>{tok.slice(1, -1)}</em>);
    }
    last = match.index + tok.length;
  }
  if (last < line.length) {
    parts.push(line.slice(last));
  }
  return parts;
}

function CodeBlock({ code, lang }: { code: string; lang: string }) {
  const [copied, setCopied] = useState(false);
  return (
    <div className="rich-code-block">
      <div className="rich-code-head">
        <span>{lang || "code"}</span>
        <button
          type="button"
          className="rich-copy-btn"
          onClick={() => {
            postHost({ type: "copyText", text: code });
            setCopied(true);
            window.setTimeout(() => setCopied(false), 1400);
          }}
        >
          {copied ? "Copied" : "Copy"}
        </button>
      </div>
      <pre><code>{code}</code></pre>
    </div>
  );
}

function relativeTimeShort(iso?: string): string {
  if (!iso) return "";
  const ts = Date.parse(iso);
  if (Number.isNaN(ts)) return "";
  const diffSec = Math.max(0, Math.floor((Date.now() - ts) / 1000));
  if (diffSec < 60) return "now";
  if (diffSec < 3600) return `${Math.floor(diffSec / 60)}m`;
  if (diffSec < 86400) return `${Math.floor(diffSec / 3600)}h`;
  if (diffSec < 2592000) return `${Math.floor(diffSec / 86400)}d`;
  return `${Math.floor(diffSec / 2592000)}mo`;
}

function ghLevel(count: number): number {
  if (count <= 0) return 0;
  if (count <= 2) return 1;
  if (count <= 5) return 2;
  if (count <= 9) return 3;
  return 4;
}

function RichGitHubCard({ data }: { data: GitHubCardData }) {
  const profileUrl = data.profileUrl || `https://github.com/${data.username}`;
  const gridDays = (data.last35 && data.last35.length > 0 ? data.last35 : data.last14) ?? [];
  const recent = (data.recent ?? []).slice(0, 3);

  return (
    <div className="rich-gh-card">
      <div className="rich-gh-head">
        <div className="rich-gh-ident">
          <div className="rich-gh-badge" aria-hidden="true">
            <BrandIcon name="github" size={20} preferNative={false} />
          </div>
          <div className="rich-gh-titles">
            <strong>@{data.username}</strong>
            <span>{data.name && data.name !== data.username ? data.name : "GitHub Activity"}</span>
          </div>
        </div>
        <button
          type="button"
          className="rich-gh-open"
          onClick={() => postHost({ type: "openURL", url: profileUrl })}
          title={`Open ${profileUrl}`}
        >
          <span>Profile</span>
          <ExternalLink size={11} strokeWidth={2} />
        </button>
      </div>

      <div className="rich-gh-stats">
        <div className="rich-gh-stat">
          <span className="rich-gh-stat-val">{data.todayCommits}</span>
          <span className="rich-gh-stat-lbl">Today</span>
        </div>
        <div className="rich-gh-stat">
          <span className="rich-gh-stat-val">
            <Flame size={11} strokeWidth={2.2} className="rich-gh-flame" />
            {data.streakDays}d
          </span>
          <span className="rich-gh-stat-lbl">Streak</span>
        </div>
        <div className="rich-gh-stat">
          <span className="rich-gh-stat-val">{data.totalYear.toLocaleString()}</span>
          <span className="rich-gh-stat-lbl">Year</span>
        </div>
      </div>

      {gridDays.length > 0 && (
        <div className="rich-gh-box">
          <div className="rich-gh-box-head">
            <span>Last {gridDays.length} days</span>
            <div className="rich-gh-legend" aria-hidden="true">
              <span>Less</span>
              <i className="rich-gh-cell lv-0" />
              <i className="rich-gh-cell lv-1" />
              <i className="rich-gh-cell lv-2" />
              <i className="rich-gh-cell lv-3" />
              <i className="rich-gh-cell lv-4" />
              <span>More</span>
            </div>
          </div>
          <div className={`rich-gh-grid ${gridDays.length <= 14 ? "cols-14" : "cols-7"}`}>
            {gridDays.map((d) => (
              <span
                key={d.date}
                className={`rich-gh-cell lv-${ghLevel(d.count)}`}
                title={`${d.date}: ${d.count} contribution${d.count === 1 ? "" : "s"}`}
              />
            ))}
          </div>
        </div>
      )}

      {recent.length > 0 && (
        <div className="rich-gh-recent">
          <div className="rich-gh-recent-lbl">Latest Activity</div>
          {recent.map((item, idx) => (
            <button
              key={`${item.repo}-${idx}`}
              type="button"
              className="rich-gh-commit"
              onClick={() => postHost({ type: "openURL", url: item.url || profileUrl })}
              title={item.message || item.repo}
            >
              <GitCommitHorizontal size={12} strokeWidth={2} className="rich-gh-commit-ico" />
              <div className="rich-gh-commit-body">
                <div className="rich-gh-commit-top">
                  <strong>{item.repo}</strong>
                  {item.pushedAt && <span className="rich-gh-age">{relativeTimeShort(item.pushedAt)}</span>}
                </div>
                {item.message && <span className="rich-gh-commit-msg">{item.message}</span>}
              </div>
            </button>
          ))}
        </div>
      )}
    </div>
  );
}

function RichImageCard({ url, alt }: { url: string; alt: string }) {
  const [failed, setFailed] = useState(false);
  if (failed) return null;
  return (
    <button
      type="button"
      className="rich-photo-card"
      onClick={() => postHost({ type: "openURL", url })}
      title={`Open ${alt}`}
    >
      <img src={url} alt={alt} loading="lazy" onError={() => setFailed(true)} />
      {alt && alt !== "Preview" && alt !== "Image" && (
        <span className="rich-photo-cap">{alt}</span>
      )}
    </button>
  );
}

export function RichChatBubble({
  text,
  role,
  withScreen,
}: {
  text: string;
  role: "user" | "assistant";
  withScreen?: boolean;
}) {
  if (role === "user") {
    return (
      <div className="msg user">
        {withScreen && (
          <div className="user-screen-badge">
            <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
              <rect x="3" y="5" width="18" height="13" rx="2.5" />
              <circle cx="12" cy="11.5" r="2.5" />
            </svg>
            <span>Screen attached</span>
          </div>
        )}
        <div>{text}</div>
      </div>
    );
  }

  const { cleanText, cards } = parseRichCards(text);

  // Split fenced ```code``` blocks from normal markdown lines
  const segments: Array<{ kind: "text"; value: string } | { kind: "code"; lang: string; value: string }> = [];
  const fenceRe = /```([a-zA-Z0-9_-]*)\n?([\s\S]*?)```/g;
  let lastIdx = 0;
  let fm: RegExpExecArray | null;
  while ((fm = fenceRe.exec(cleanText)) !== null) {
    if (fm.index > lastIdx) {
      segments.push({ kind: "text", value: cleanText.slice(lastIdx, fm.index) });
    }
    segments.push({ kind: "code", lang: fm[1] || "", value: fm[2].trimEnd() });
    lastIdx = fm.index + fm[0].length;
  }
  if (lastIdx < cleanText.length) {
    segments.push({ kind: "text", value: cleanText.slice(lastIdx) });
  }

  return (
    <div className="msg assistant rich-msg">
      {segments.map((seg, sIdx) =>
        seg.kind === "code" ? (
          <CodeBlock key={`cb-${sIdx}`} lang={seg.lang} code={seg.value} />
        ) : (
          <div key={`tx-${sIdx}`} className="rich-text-seg">
            {seg.value.split("\n").map((line, lIdx) => {
              const trimmed = line.trim();
              if (!trimmed) return <div key={`sp-${lIdx}`} className="rich-spacer" />;
              const bullet = trimmed.match(/^[-*•]\s+(.*)$/);
              if (bullet) {
                return (
                  <div key={`li-${lIdx}`} className="rich-bullet">
                    <span className="rich-dot" aria-hidden="true">·</span>
                    <span>{renderInlineMarkdown(bullet[1], `${sIdx}-${lIdx}`)}</span>
                  </div>
                );
              }
              return (
                <div key={`ln-${lIdx}`}>{renderInlineMarkdown(line, `${sIdx}-${lIdx}`)}</div>
              );
            })}
          </div>
        ),
      )}

      {cards.length > 0 && (
        <div className="rich-cards">
          {cards.map((card, cIdx) => {
            if (card.kind === "github") {
              return <RichGitHubCard key={`gh-${cIdx}`} data={card.data} />;
            }
            if (card.kind === "youtube") {
              return (
                <button
                  key={`yt-${cIdx}`}
                  type="button"
                  className="rich-yt-card"
                  onClick={() => postHost({ type: "openURL", url: card.url })}
                  title={`Play on YouTube: ${card.title}`}
                >
                  <div className="rich-yt-thumb-wrap">
                    <img src={card.thumbUrl} alt={card.title} loading="lazy" />
                    <span className="rich-yt-play" aria-hidden="true">
                      <svg width="14" height="14" viewBox="0 0 24 24" fill="currentColor">
                        <path d="M8 5.5v13l11-6.5-11-6.5z" />
                      </svg>
                    </span>
                  </div>
                  <div className="rich-yt-meta">
                    <strong>{card.title}</strong>
                    <span>youtube.com ↗</span>
                  </div>
                </button>
              );
            }
            if (card.kind === "image") {
              return <RichImageCard key={`img-${cIdx}`} url={card.url} alt={card.alt} />;
            }
            if (card.kind === "map") {
              return (
                <div key={`map-${cIdx}`} className="rich-map-card">
                  <div className="rich-map-top">
                    <div className="rich-map-pin" aria-hidden="true">
                      <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round">
                        <path d="M12 21s-6.5-5.6-6.5-11a6.5 6.5 0 1 1 13 0c0 5.4-6.5 11-6.5 11Z" />
                        <circle cx="12" cy="10" r="2.3" />
                      </svg>
                    </div>
                    <div className="rich-map-info">
                      <strong>{card.label}</strong>
                      <span>Interactive Map Pin</span>
                    </div>
                  </div>
                  <div className="rich-map-actions">
                    <button
                      type="button"
                      className="gpill xs"
                      onClick={() => postHost({ type: "openURL", url: card.appleUrl })}
                    >
                      Apple Maps
                    </button>
                    <button
                      type="button"
                      className="gpill xs active"
                      onClick={() => postHost({ type: "openURL", url: card.googleUrl })}
                    >
                      Google Maps ↗
                    </button>
                  </div>
                </div>
              );
            }
            return (
              <button
                key={`lnk-${cIdx}`}
                type="button"
                className="rich-link-card"
                onClick={() => postHost({ type: "openURL", url: card.url })}
                title={card.url}
              >
                <div className="rich-link-info">
                  <strong>{card.label}</strong>
                  <span>{card.domain}</span>
                </div>
                <svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round">
                  <path d="M14 4h6v6M10 14L20 4M20 14v4a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h4" />
                </svg>
              </button>
            );
          })}
        </div>
      )}
    </div>
  );
}
