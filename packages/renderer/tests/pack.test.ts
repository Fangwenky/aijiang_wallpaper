import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';
import { collectAssetPaths, validateCharacterPack } from '../src/character/pack';

const repoRoot = resolve(import.meta.dirname, '../../..');
const manifestPath = resolve(repoRoot, 'resources/characters/aijiang-original-default/character.json');

describe('character pack validation', () => {
  it('accepts the bundled original placeholder pack', () => {
    const raw = JSON.parse(readFileSync(manifestPath, 'utf8'));
    const pack = validateCharacterPack(raw);
    expect(pack.format).toBe('aijiang-character');
    expect(pack.id).toBe('aijiang-original-default');
    expect(pack.layers.length).toBeGreaterThanOrEqual(6);
    expect(pack.layers[0]!.z).toBeLessThanOrEqual(pack.layers[pack.layers.length - 1]!.z);
    const assets = collectAssetPaths(pack);
    expect(assets.some((p) => p.includes('eyes-open'))).toBe(true);
    expect(assets.some((p) => p.includes('eyes-closed'))).toBe(true);
    expect(assets.includes('layers/40-eyes-open.png')).toBe(true);
  });

  it('rejects wrong format/version', () => {
    expect(() => validateCharacterPack({})).toThrow();
    expect(() => validateCharacterPack({ format: 'aijiang-character', formatVersion: 2 })).toThrow();
  });

  it('rejects remote URLs and path traversal in layer paths', () => {
    const raw = JSON.parse(readFileSync(manifestPath, 'utf8'));
    raw.layers[0].src = 'https://example.com/x.png';
    expect(() => validateCharacterPack(raw)).toThrow();
    const raw2 = JSON.parse(readFileSync(manifestPath, 'utf8'));
    raw2.layers[0].src = '../../secret.png';
    expect(() => validateCharacterPack(raw2)).toThrow();
    const raw3 = JSON.parse(readFileSync(manifestPath, 'utf8'));
    raw3.layers[0].src = '/etc/passwd.png';
    expect(() => validateCharacterPack(raw3)).toThrow();
  });

  it('rejects duplicate layer ids and invalid ids', () => {
    const raw = JSON.parse(readFileSync(manifestPath, 'utf8'));
    raw.layers[1].id = raw.layers[0].id;
    expect(() => validateCharacterPack(raw)).toThrow();
    const raw2 = JSON.parse(readFileSync(manifestPath, 'utf8'));
    raw2.id = 'Bad ID!';
    expect(() => validateCharacterPack(raw2)).toThrow();
  });

  it('accepts optional video (HEVC mp4/mov) and dialogue paths; rejects unsafe paths', () => {
    const raw = JSON.parse(readFileSync(manifestPath, 'utf8'));
    const validDialogue = { ...raw, dialogue: 'dialogue.json' };
    expect(validateCharacterPack(validDialogue).dialogue).toBe('dialogue.json');
    const validVideo = { ...raw, video: { src: 'video/aura-alpha.mp4', mode: 'replace', fps: 15 } };
    const p = validateCharacterPack(validVideo);
    expect(p.video?.src).toBe('video/aura-alpha.mp4');
    expect(p.video?.mode).toBe('replace');
    expect(collectAssetPaths(p)).toContain('video/aura-alpha.mp4');
    expect(() => validateCharacterPack({ ...raw, video: { src: 'https://example.com/a.mp4' } })).toThrow();
    expect(() => validateCharacterPack({ ...raw, video: { src: '../a.mp4' } })).toThrow();
    expect(() => validateCharacterPack({ ...raw, video: { src: 'video/a.webm' } })).toThrow();
    expect(() => validateCharacterPack({ ...raw, video: { src: 'video/a.mp4', mode: 'overlay' } })).toThrow();
    expect(() => validateCharacterPack({ ...raw, dialogue: '../dialogue.json' })).toThrow();
    expect(() => validateCharacterPack({ ...raw, dialogue: 'dialogue.js' })).toThrow();
  });

  it('accepts the bundled video demo pack with dialogue', () => {
    const demoPath = resolve(repoRoot, 'resources/characters/aijiang-original-video-demo/character.json');
    const demo = validateCharacterPack(JSON.parse(readFileSync(demoPath, 'utf8')));
    expect(demo.video?.mode).toBe('replace');
    expect(collectAssetPaths(demo)).toContain(demo.video!.src);
    expect(demo.dialogue).toBe('dialogue.json');
  });
});
