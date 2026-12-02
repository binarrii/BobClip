function parseByteRange(rangeHeader, total) {
  const match = /^bytes=(\d*)-(\d*)$/i.exec(rangeHeader.trim());
  if (!match) return null;
  const [, rawStart, rawEnd] = match;
  if (rawStart === '' && rawEnd === '') return null;

  let start;
  let end;
  if (rawStart === '') {
    const suffixLength = Number(rawEnd);
    if (!Number.isSafeInteger(suffixLength) || suffixLength <= 0) return null;
    start = Math.max(0, total - suffixLength);
    end = total - 1;
  } else {
    start = Number(rawStart);
    end = rawEnd === '' ? total - 1 : Math.min(Number(rawEnd), total - 1);
  }

  if (!Number.isSafeInteger(start) || !Number.isSafeInteger(end)) return null;
  if (start < 0 || start >= total || end < start) return null;
  return { start, end };
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const isMediaMp4 = url.pathname.startsWith('/media/') && url.pathname.endsWith('.mp4');

    if (!isMediaMp4 || (request.method !== 'GET' && request.method !== 'HEAD')) {
      return env.ASSETS.fetch(request);
    }

    const assetRequest = new Request(url.toString(), { method: 'GET' });
    const assetResponse = await env.ASSETS.fetch(assetRequest);
    if (assetResponse.status !== 200) {
      return assetResponse;
    }

    const bytes = await assetResponse.arrayBuffer();
    const total = bytes.byteLength;
    const headers = new Headers();
    headers.set('Content-Type', assetResponse.headers.get('Content-Type') || 'video/mp4');
    headers.set('Accept-Ranges', 'bytes');
    headers.set('Cache-Control', 'public, max-age=604800, stale-while-revalidate=86400');
    headers.set('X-Content-Type-Options', 'nosniff');
    const etag = assetResponse.headers.get('ETag');
    if (etag) headers.set('ETag', etag);

    const rangeHeader = request.headers.get('Range');
    if (!rangeHeader) {
      headers.set('Content-Length', String(total));
      return new Response(request.method === 'HEAD' ? null : bytes, {
        status: 200,
        headers,
      });
    }

    const range = parseByteRange(rangeHeader, total);
    if (!range) {
      headers.set('Content-Range', `bytes */${total}`);
      headers.set('Content-Length', '0');
      return new Response(null, { status: 416, headers });
    }

    const slice = bytes.slice(range.start, range.end + 1);
    headers.set('Content-Range', `bytes ${range.start}-${range.end}/${total}`);
    headers.set('Content-Length', String(slice.byteLength));
    return new Response(request.method === 'HEAD' ? null : slice, {
      status: 206,
      headers,
    });
  },
};
