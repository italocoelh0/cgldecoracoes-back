'use strict';

const http = require('node:http');
const crypto = require('node:crypto');
const path = require('node:path');
const sharp = require('sharp');

const DIRECTUS_URL = (process.env.DIRECTUS_URL || 'http://directus:8055').replace(/\/+$/, '');
const DIRECTUS_TOKEN = process.env.DIRECTUS_TOKEN || '';
const OPTIMIZER_TOKEN = process.env.OPTIMIZER_TOKEN || '';
const MAX_EDGE = Number.parseInt(process.env.MAX_EDGE || '2560', 10);
const WEBP_QUALITY = Number.parseInt(process.env.WEBP_QUALITY || '82', 10);
const MAX_INPUT_BYTES = Number.parseInt(process.env.MAX_INPUT_BYTES || String(20 * 1024 * 1024), 10);
const PORT = Number.parseInt(process.env.PORT || '3000', 10);
const MARKER = '[opt]';
const ALLOWED_MIME = new Set(
  (process.env.ALLOWED_MIME ||
    'image/jpeg,image/png,image/webp,image/avif,image/heic,image/heif')
    .split(',')
    .map((m) => m.trim().toLowerCase())
    .filter(Boolean),
);

if (!DIRECTUS_TOKEN) {
  console.error('DIRECTUS_TOKEN ausente: defina um token estático de serviço com permissão sobre directus_files.');
  process.exit(1);
}
if (!OPTIMIZER_TOKEN) {
  console.error('OPTIMIZER_TOKEN ausente: defina o segredo compartilhado usado pelo Flow do Directus.');
  process.exit(1);
}

const inFlight = new Set();

function log(...args) {
  console.log(new Date().toISOString(), ...args);
}

function safeEqual(a, b) {
  const ab = Buffer.from(String(a));
  const bb = Buffer.from(String(b));
  if (ab.length !== bb.length) return false;
  return crypto.timingSafeEqual(ab, bb);
}

function authorized(req) {
  const header = req.headers.authorization || '';
  const token = header.startsWith('Bearer ') ? header.slice(7) : '';
  return token.length > 0 && safeEqual(token, OPTIMIZER_TOKEN);
}

function sendJson(res, status, body) {
  const payload = JSON.stringify(body);
  res.writeHead(status, { 'content-type': 'application/json; charset=utf-8', 'content-length': Buffer.byteLength(payload) });
  res.end(payload);
}

async function readJson(req, limit = 64 * 1024) {
  const chunks = [];
  let size = 0;
  for await (const chunk of req) {
    size += chunk.length;
    if (size > limit) throw new Error('corpo da requisição grande demais');
    chunks.push(chunk);
  }
  if (size === 0) return {};
  return JSON.parse(Buffer.concat(chunks).toString('utf8'));
}

async function directusFetch(urlPath, init = {}) {
  const res = await fetch(`${DIRECTUS_URL}${urlPath}`, {
    ...init,
    headers: { Authorization: `Bearer ${DIRECTUS_TOKEN}`, ...(init.headers || {}) },
    signal: AbortSignal.timeout(120000),
  });
  return res;
}

async function getFileMeta(id) {
  const res = await directusFetch(
    `/files/${encodeURIComponent(id)}?fields=id,filename_download,type,filesize,title,description,width,height`,
  );
  if (!res.ok) throw new Error(`metadata ${id}: HTTP ${res.status}`);
  const json = await res.json();
  return json.data;
}

async function downloadFile(id) {
  const res = await directusFetch(`/assets/${encodeURIComponent(id)}?download=1`);
  if (!res.ok) throw new Error(`download ${id}: HTTP ${res.status}`);
  const declared = Number.parseInt(res.headers.get('content-length') || '0', 10);
  if (declared > MAX_INPUT_BYTES) throw new Error(`arquivo ${id} acima do limite (${declared} bytes)`);
  const buffer = Buffer.from(await res.arrayBuffer());
  if (buffer.length > MAX_INPUT_BYTES) throw new Error(`arquivo ${id} acima do limite (${buffer.length} bytes)`);
  return buffer;
}

async function processImage(input) {
  const meta = await sharp(input, { failOn: 'none' }).metadata();
  if (!meta.width || !meta.height) throw new Error('imagem sem dimensões legíveis');

  const edge = Math.max(meta.width, meta.height);
  const needsResize = edge > MAX_EDGE;
  let pipeline = sharp(input, { failOn: 'none', limitInputPixels: 268402689 }).rotate();

  if (needsResize) {
    pipeline = pipeline.resize({
      width: MAX_EDGE,
      height: MAX_EDGE,
      fit: 'inside',
      withoutEnlargement: true,
    });
  }

  const keepAlpha = Boolean(meta.hasAlpha);
  const out = keepAlpha
    ? await pipeline.png({ compressionLevel: 9 }).toBuffer({ resolveWithObject: true })
    : await pipeline.webp({ quality: WEBP_QUALITY }).toBuffer({ resolveWithObject: true });

  return { meta, needsResize, keepAlpha, ...out };
}

function outputName(filename, keepAlpha) {
  const parsed = path.parse(filename || 'imagem');
  return `${parsed.name}${keepAlpha ? '.png' : '.webp'}`;
}

function withMarker(description) {
  const base = (description || '').trim();
  return base.includes(MARKER) ? base : `${base} ${MARKER}`.trim();
}

async function replaceFile(id, data, mime, filename, description) {
  const form = new FormData();
  form.append('file', new Blob([data], { type: mime }), filename);

  const res = await fetch(`${DIRECTUS_URL}/files/${encodeURIComponent(id)}`, {
    method: 'PATCH',
    headers: { Authorization: `Bearer ${DIRECTUS_TOKEN}` },
    body: form,
    signal: AbortSignal.timeout(120000),
  });
  if (!res.ok) {
    const text = await res.text().catch(() => '');
    throw new Error(`substituição ${id}: HTTP ${res.status} ${text.slice(0, 300)}`);
  }

  // O PATCH multipart não persiste a descrição; e o metadata antigo (EXIF/GPS)
  // continua no banco mesmo após o arquivo ser substituído. Limpa os dois.
  const meta = await fetch(`${DIRECTUS_URL}/files/${encodeURIComponent(id)}`, {
    method: 'PATCH',
    headers: { Authorization: `Bearer ${DIRECTUS_TOKEN}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ description: withMarker(description), metadata: null }),
    signal: AbortSignal.timeout(30000),
  });
  if (!meta.ok) throw new Error(`metadados ${id}: HTTP ${meta.status}`);
  return meta.json();
}


async function optimize(id) {
  if (inFlight.has(id)) return { ok: true, file_id: id, skipped: 'em processamento' };
  inFlight.add(id);
  try {
    const file = await getFileMeta(id);
    if (!file) throw new Error(`arquivo ${id} não encontrado`);
    if (file.description && String(file.description).includes(MARKER)) {
      return { ok: true, file_id: id, skipped: 'já otimizado' };
    }
    if (!ALLOWED_MIME.has(String(file.type || '').toLowerCase())) {
      return { ok: true, file_id: id, skipped: `mime não suportado: ${file.type}` };
    }

    const input = await downloadFile(id);
    const { meta, needsResize, keepAlpha, data, info } = await processImage(input);

    const hasExif = Boolean(meta.exif);
    if (!needsResize && !hasExif && data.length >= input.length) {
      return {
        ok: true,
        file_id: id,
        skipped: 'sem ganho',
        before: input.length,
        after: data.length,
      };
    }

    const mime = keepAlpha ? 'image/png' : 'image/webp';
    const filename = outputName(file.filename_download, keepAlpha);
    await replaceFile(id, data, mime, filename, file.description);

    log(`otimizado ${id} ${file.filename_download} → ${filename}: ${input.length} → ${data.length} bytes (${info.width}x${info.height})`);
    return {
      ok: true,
      file_id: id,
      before: input.length,
      after: data.length,
      mime,
      width: info.width,
      height: info.height,
    };
  } finally {
    inFlight.delete(id);
  }
}

const server = http.createServer(async (req, res) => {
  try {
    if (req.method === 'GET' && req.url === '/health') {
      return sendJson(res, 200, { ok: true });
    }
    if (req.method === 'POST' && req.url === '/optimize') {
      if (!authorized(req)) return sendJson(res, 401, { ok: false, error: 'não autorizado' });
      const body = await readJson(req);
      const id = body.file_id || body.key || body.id;
      if (!id) return sendJson(res, 400, { ok: false, error: 'file_id ausente' });
      const result = await optimize(String(id));
      if (result.skipped) log(`ignorado ${id}: ${result.skipped}`);
      return sendJson(res, 200, result);
    }
    return sendJson(res, 404, { ok: false, error: 'rota não encontrada' });
  } catch (error) {
    log('erro:', error.message);
    return sendJson(res, 500, { ok: false, error: error.message });
  }
});

server.listen(PORT, '0.0.0.0', () => log(`optimizer ouvindo em :${PORT} (max ${MAX_EDGE}px, webp q${WEBP_QUALITY})`));

for (const signal of ['SIGTERM', 'SIGINT']) {
  process.on(signal, () => server.close(() => process.exit(0)));
}
