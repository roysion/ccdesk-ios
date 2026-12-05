// 粗筛：括号/字符串/注释平衡，以及几类明显写错的模式。
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';

const root = 'Sources';
const files = [];
(function walk(dir) {
  for (const name of readdirSync(dir)) {
    const path = join(dir, name);
    if (statSync(path).isDirectory()) walk(path);
    else if (path.endsWith('.swift')) files.push(path);
  }
})(root);

for (const file of files) {
  const src = readFileSync(file, 'utf8');
  let depth = 0;
  let paren = 0;
  let line = 1;
  let state = 'code';
  const issues = [];
  for (let i = 0; i < src.length; i++) {
    const c = src[i];
    const n = src[i + 1];
    if (c === '\n') line++;
    if (state === 'code') {
      if (c === '/' && n === '/') { state = 'line'; i++; continue; }
      if (c === '/' && n === '*') { state = 'block'; i++; continue; }
      if (c === '"') { state = 'string'; continue; }
      if (c === '{') depth++;
      if (c === '}') { depth--; if (depth < 0) { issues.push(`多余 } 行 ${line}`); depth = 0; } }
      if (c === '(') paren++;
      if (c === ')') { paren--; if (paren < 0) { issues.push(`多余 ) 行 ${line}`); paren = 0; } }
    } else if (state === 'line') {
      if (c === '\n') state = 'code';
    } else if (state === 'block') {
      if (c === '*' && n === '/') { state = 'code'; i++; }
    } else if (state === 'string') {
      if (c === '\\') { i++; continue; }
      if (c === '"') state = 'code';
    }
  }
  if (depth !== 0) issues.push(`花括号不平衡 depth=${depth}`);
  if (paren !== 0) issues.push(`圆括号不平衡 depth=${paren}`);
  if (state === 'string') issues.push('字符串未闭合');
  if (state === 'block') issues.push('块注释未闭合');
  if (/\?\.\(/.test(src)) issues.push('出现 ?.(');
  if (issues.length) console.log(file, '→', issues.join('；'));
}

console.log(`扫描 ${files.length} 个文件完成`);
