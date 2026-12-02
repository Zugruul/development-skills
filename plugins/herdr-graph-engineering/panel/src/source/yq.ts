// A session file's text (YAML) as JSON text, by yq. The text goes on standard input: yq never
// gets a path, so a file replaced by a FIFO or grown past the limit after the panel read its
// bounded snapshot cannot block yq or pass the limit (panel UX plan, PR 2, step 8).

import {spawn} from 'node:child_process';

export function yamlToJson(text: string, yq = 'yq', timeoutMs = 30_000): Promise<string> {
  return new Promise((resolve, reject) => {
    const child = spawn(yq, ['-o=json', '-p=yaml', '-'], {stdio: ['pipe', 'pipe', 'pipe'], timeout: timeoutMs});
    let out = '';
    let err = '';
    child.stdout.on('data', (d: Buffer) => { out += d.toString(); });
    child.stderr.on('data', (d: Buffer) => { err += d.toString(); });
    child.on('error', reject);
    child.on('close', (code) => (code === 0 ? resolve(out) : reject(new Error(err.trim().split('\n')[0] || `yq exit ${code}`))));
    child.stdin.on('error', () => undefined); // yq that ends early: its exit code says why
    child.stdin.end(text);
  });
}
