// The Word report: for each code, its definition and every quotation with its source,
// under a heading for each group. The same layout as the Mac's (exportReport in
// Sources/Hark/ProjectModel+Analysis.swift). Plain TypeScript with no UI, so it can be
// tested with Node. A .docx is a zip of XML files; this writes one with no dependencies.
import * as core from "./core.ts";
import type { ProjectFile, Quotation } from "./core.ts";

// ── Report ───────────────────────────────────────────────────────────────

interface Para {
  text: string;
  size?: number;          // points
  bold?: boolean;
  italic?: boolean;
  grey?: boolean;
  after?: number;         // space after, in points
  indent?: number;        // left indent, in points
  heading?: number;       // outline level, so Word's navigation pane lists it
}

/** Quotations in reading order: by document, then passage, then position. */
export function sortedForReport(p: ProjectFile, qs: Quotation[]): Quotation[] {
  const docOrder = new Map(p.documents.map((d, i) => [d.id, i]));
  const segOrder = new Map(p.documents.flatMap((d) => d.segments.map((s, i) => [s.id, i] as const)));
  const key = (q: Quotation) => [docOrder.get(q.documentID) ?? 0, segOrder.get(q.segmentID) ?? 0, q.location];
  return [...qs].sort((a, b) => {
    const x = key(a), y = key(b);
    return x[0] - y[0] || x[1] - y[1] || x[2] - y[2];
  });
}

/** The report's paragraphs for some codes (in codebook order). */
export function reportParagraphs(p: ProjectFile, codeIDs: string[], title: string, projectName: string, date = new Date()): Para[] {
  const out: Para[] = [];
  const n = p.documents.length;
  const when = date.toLocaleDateString(undefined, { year: "numeric", month: "long", day: "numeric" });
  out.push({ text: title, size: 20, bold: true, after: 4, heading: 0 });
  out.push({ text: `${projectName} · ${n} document${n === 1 ? "" : "s"} · exported ${when}`, grey: true, after: 14 });
  if (p.researchQuestion) out.push({ text: `Research question: ${p.researchQuestion}`, italic: true, after: 14 });

  const wanted = new Set(codeIDs);
  let lastGroup: string | null | undefined = undefined; // undefined: no heading yet; null: "ungrouped"
  for (const c of core.codesInBookOrder(p)) {
    if (!wanted.has(c.id)) continue;
    if (wanted.size > 1 && lastGroup !== (c.groupID ?? null)) {
      lastGroup = c.groupID ?? null;
      const g = c.groupID ? core.findGroup(p, c.groupID) : undefined;
      if (g) {
        out.push({ text: g.name.toLocaleUpperCase(), size: 13, bold: true, grey: true, after: g.memo ? 2 : 10, heading: 1 });
        if (g.memo) out.push({ text: g.memo, italic: true, grey: true, after: 10 });
      } else if (p.groups.length) {
        out.push({ text: "UNGROUPED CODES", size: 13, bold: true, grey: true, after: 10, heading: 1 });
      }
    }
    const qs = sortedForReport(p, core.quotationsWith(p, c.id));
    const docs = new Set(qs.map((q) => q.documentID)).size;
    out.push({ text: c.name, size: 15, bold: true, after: 2, heading: wanted.size > 1 ? 2 : 1 });
    out.push({ text: `${qs.length} quotation${qs.length === 1 ? "" : "s"} in ${docs} document${docs === 1 ? "" : "s"}`, grey: true, after: 6 });
    if (c.definition) out.push({ text: `Definition: ${c.definition}`, italic: true, after: 8 });
    for (const q of qs) {
      out.push({ text: `“${q.text}”`, after: 1, indent: 18 });
      out.push({ text: `— ${core.citation(p, q)}`, grey: true, after: q.comment ? 2 : 10, indent: 18 });
      if (q.comment) out.push({ text: `Comment: ${q.comment}`, italic: true, grey: true, after: 10, indent: 18 });
    }
    out.push({ text: "", after: 10 });
  }
  return out;
}

/** A Word report as .docx bytes. */
export function reportDocx(p: ProjectFile, codeIDs: string[], title: string, projectName: string, date = new Date()): Uint8Array {
  const paras = reportParagraphs(p, codeIDs, title, projectName, date);
  return zip([
    { name: "[Content_Types].xml", data: CONTENT_TYPES },
    { name: "_rels/.rels", data: RELS },
    { name: "docProps/core.xml", data: coreProps(title, date) },
    { name: "word/document.xml", data: documentXML(paras, usesLetter()) },
  ]);
}

// ── WordprocessingML ─────────────────────────────────────────────────────

const XML = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';

const CONTENT_TYPES = XML +
  '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">' +
  '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>' +
  '<Default Extension="xml" ContentType="application/xml"/>' +
  '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>' +
  '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>' +
  "</Types>";

const RELS = XML +
  '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' +
  '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>' +
  '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>' +
  "</Relationships>";

function coreProps(title: string, date: Date): string {
  const stamp = date.toISOString().replace(/\.\d{3}Z$/, "Z");
  return XML +
    '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" ' +
    'xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" ' +
    'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">' +
    `<dc:title>${esc(title)}</dc:title><dc:creator>Hark</dc:creator>` +
    `<dcterms:created xsi:type="dcterms:W3CDTF">${stamp}</dcterms:created>` +
    "</cp:coreProperties>";
}

/** Escapes text for XML, dropping control characters XML can't hold. */
function esc(s: string): string {
  return s
    .replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F￾￿]/g, "")
    .replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
}

function paragraphXML(p: Para): string {
  const ppr =
    (p.heading != null ? `<w:outlineLvl w:val="${p.heading}"/>` : "") +
    `<w:spacing w:before="0" w:after="${Math.round((p.after ?? 6) * 20)}"/>` +
    (p.indent ? `<w:ind w:left="${Math.round(p.indent * 20)}"/>` : "");
  const rpr =
    '<w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:cs="Arial"/>' +
    (p.bold ? "<w:b/>" : "") + (p.italic ? "<w:i/>" : "") +
    (p.grey ? '<w:color w:val="666666"/>' : "") +
    `<w:sz w:val="${Math.round((p.size ?? 11) * 2)}"/>`;
  // Line breaks inside a passage (a multi-line comment, say) become <w:br/>.
  const runs = p.text.split(/\r?\n/).map((line, i) => (i ? "<w:br/>" : "") + `<w:t xml:space="preserve">${esc(line)}</w:t>`).join("");
  return `<w:p><w:pPr>${ppr}</w:pPr>${p.text ? `<w:r><w:rPr>${rpr}</w:rPr>${runs}</w:r>` : ""}</w:p>`;
}

/** US Letter where it's the norm, A4 elsewhere. */
function usesLetter(): boolean {
  const lang = typeof navigator !== "undefined" ? navigator.language : "";
  return /^[a-z]{2,3}-(US|CA|MX|PH|CL|CO|VE)$/i.test(lang);
}

function documentXML(paras: Para[], letter: boolean): string {
  return XML +
    '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>' +
    paras.map(paragraphXML).join("") +
    `<w:sectPr><w:pgSz w:w="${letter ? 12240 : 11906}" w:h="${letter ? 15840 : 16838}"/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="708" w:footer="708" w:gutter="0"/></w:sectPr>` +
    "</w:body></w:document>";
}

// ── Zip (stored, no compression) ─────────────────────────────────────────

const CRC_TABLE = (() => {
  const t = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    t[n] = c >>> 0;
  }
  return t;
})();

export function crc32(data: Uint8Array): number {
  let c = 0xffffffff;
  for (const b of data) c = CRC_TABLE[(c ^ b) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

/** A zip archive of the files, stored without compression (Word reads that fine). */
export function zip(files: { name: string; data: string | Uint8Array }[]): Uint8Array {
  const enc = new TextEncoder();
  const entries = files.map((f) => ({ name: enc.encode(f.name), data: typeof f.data === "string" ? enc.encode(f.data) : f.data }));
  const chunks: Uint8Array[] = [];
  const central: Uint8Array[] = [];
  let offset = 0;
  // A fixed timestamp (1 Jan 2000): Word doesn't need one, and the output is reproducible.
  const time = 0, day = ((2000 - 1980) << 9) | (1 << 5) | 1;
  for (const e of entries) {
    const crc = crc32(e.data);
    const local = new DataView(new ArrayBuffer(30));
    local.setUint32(0, 0x04034b50, true);
    local.setUint16(4, 20, true);          // version needed
    local.setUint16(6, 0x0800, true);      // UTF-8 names
    local.setUint16(8, 0, true);           // stored
    local.setUint16(10, time, true);
    local.setUint16(12, day, true);
    local.setUint32(14, crc, true);
    local.setUint32(18, e.data.length, true);
    local.setUint32(22, e.data.length, true);
    local.setUint16(26, e.name.length, true);
    local.setUint16(28, 0, true);
    chunks.push(new Uint8Array(local.buffer), e.name, e.data);

    const dir = new DataView(new ArrayBuffer(46));
    dir.setUint32(0, 0x02014b50, true);
    dir.setUint16(4, 20, true);            // made by
    dir.setUint16(6, 20, true);            // version needed
    dir.setUint16(8, 0x0800, true);
    dir.setUint16(10, 0, true);
    dir.setUint16(12, time, true);
    dir.setUint16(14, day, true);
    dir.setUint32(16, crc, true);
    dir.setUint32(20, e.data.length, true);
    dir.setUint32(24, e.data.length, true);
    dir.setUint16(28, e.name.length, true);
    dir.setUint32(42, offset, true);       // where the local header is
    central.push(new Uint8Array(dir.buffer), e.name);
    offset += 30 + e.name.length + e.data.length;
  }
  const dirSize = central.reduce((n, c) => n + c.length, 0);
  const end = new DataView(new ArrayBuffer(22));
  end.setUint32(0, 0x06054b50, true);
  end.setUint16(8, entries.length, true);
  end.setUint16(10, entries.length, true);
  end.setUint32(12, dirSize, true);
  end.setUint32(16, offset, true);
  const all = [...chunks, ...central, new Uint8Array(end.buffer)];
  const out = new Uint8Array(all.reduce((n, c) => n + c.length, 0));
  let at = 0;
  for (const c of all) { out.set(c, at); at += c.length; }
  return out;
}
