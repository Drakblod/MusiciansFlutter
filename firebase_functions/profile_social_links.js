'use strict';

const hosts = {
  spotify: new Set(['open.spotify.com', 'spotify.com', 'www.spotify.com', 'artists.spotify.com']),
  youtube: new Set(['youtube.com', 'www.youtube.com', 'm.youtube.com', 'music.youtube.com', 'youtu.be']),
};
const maxAdditionalLinks = 9;
const maxUrlLength = 2048;

function normalize(service, input) {
  if (typeof input !== 'string') return null;
  let value = input.trim();
  if (!value || value.length > maxUrlLength || /[\s\\\x00-\x1f\x7f]/.test(value)) return null;
  const spotifyUri = service === 'spotify' &&
    /^spotify:(artist|album|track|playlist|show|episode|user):([a-z0-9._-]+)$/i.exec(value);
  if (spotifyUri) value = `https://open.spotify.com/${spotifyUri[1].toLowerCase()}/${spotifyUri[2]}`;
  try {
    const absolute = value.includes('://') ? value : 'https://' + value;
    const url = new URL(absolute);
    const authority = absolute.split('/')[2];
    if (!['https:', 'http:'].includes(url.protocol) || !hosts[service].has(url.hostname) ||
        authority.includes('@') || authority.includes(':')) return null;
    const parts = url.pathname.split('/').filter(Boolean).map(decodeURIComponent);
    decodeURIComponent(url.search);
    if (!parts.length) return null;
    if (service === 'youtube' && url.hostname !== 'youtu.be') {
      if (parts[0] === 'watch' && !url.searchParams.get('v')) return null;
      if (['channel', 'user', 'c', 'shorts', 'live', 'embed'].includes(parts[0]) && parts.length < 2) return null;
      if (parts[0] === '@') return null;
    }
    if (service === 'spotify' && ['artist', 'album', 'track', 'playlist', 'show', 'episode', 'user']
      .includes(parts[0]) && parts.length < 2) return null;
    url.protocol = 'https:';
    url.hash = '';
    return url.href.length <= maxUrlLength ? url.href : null;
  } catch (_) {
    return null;
  }
}

function identity(service, normalized) {
  const url = new URL(normalized);
  const parts = url.pathname.split('/').filter(Boolean).map(decodeURIComponent);
  if (service === 'youtube') {
    const videoId = url.hostname === 'youtu.be' ? parts[0]
      : parts[0] === 'watch' ? url.searchParams.get('v')
      : ['shorts', 'live', 'embed'].includes(parts[0]) ? parts[1] : null;
    if (videoId) return 'video:' + videoId;
    if (parts[0].startsWith('@')) parts[0] = parts[0].toLowerCase();
    return 'youtube.com/' + parts.join('/');
  }
  const host = url.hostname === 'artists.spotify.com' ? url.hostname : 'open.spotify.com';
  return host + '/' + parts.join('/');
}

function additionalLinks(service, value, { primary, strict = false } = {}) {
  if (strict && (!Array.isArray(value) || value.length > maxAdditionalLinks)) return null;
  const raw = Array.isArray(value) ? value.slice(0, maxAdditionalLinks)
    : Array.from({ length: maxAdditionalLinks }, (_, i) => value?.[i]);
  const seen = new Set();
  const normalizedPrimary = normalize(service, primary);
  if (normalizedPrimary) seen.add(identity(service, normalizedPrimary));
  const links = [];
  for (const item of raw) {
    const link = normalize(service, item);
    if (!link || seen.has(identity(service, link))) {
      if (strict) return null;
      continue;
    }
    seen.add(identity(service, link));
    links.push(link);
  }
  return links;
}

module.exports = { additionalLinks };
