#!/usr/bin/env node
'use strict';
// Zalo PV — iOSVN (iosvn.com.vn)
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Kiểm và ký nội dung mà Zalỏ tự kéo về. Chạy trên máy của bạn, cần Node 18 trở lên, không cần cài gì thêm.
//   node remote/ky.js tao-khoa   một lần duy nhất, trước khi dựng IPA đầu tiên có tính năng này
//   node remote/ky.js ky         sau mỗi lần sửa noi-dung.json
//   node remote/ky.js kiem-tra   chỉ kiểm, không ghi gì
// Khoá ký nằm ngoài kho mã: ~/.iosvn/zalo-remote.pem. Lộ khoá là người khác đưa được nội dung vào app của
// mọi người; mất khoá là IPA đã phát hành không nhận nội dung mới được nữa.
const fs = require('node:fs'), os = require('node:os'), path = require('node:path'), crypto = require('node:crypto');

const HERE = __dirname, SRC = path.join(HERE, '..', 'ZaloTweak', 'src');
const FILES = { content: path.join(HERE, 'noi-dung.json'), signed: path.join(HERE, 'zalo.txt'), header: path.join(SRC, 'PVRemoteKey.h'), key: process.env.IOSVN_KEY || path.join(os.homedir(), '.iosvn', 'zalo-remote.pem') };
const read = (file) => fs.readFileSync(file, 'utf8');

// Tên công tắc và tên trang lấy thẳng từ mã, để hai bên không lệch nhau.
const between = (text, from, to) => { const at = text.indexOf(from); return at < 0 ? '' : text.slice(at, text.indexOf(to, at)); };
const switches = () => [...between(read(path.join(SRC, 'PVRemote.m')), '*switches(void) {', '}; });').matchAll(/@"([a-z.]+)": @\[/g)].map((m) => m[1]);
const pages = () => [...between(read(path.join(SRC, 'PVCallUI.m')), 'UIViewController *PVPageNamed(', '}; });').matchAll(/@"([a-z-]+)": @\[/g)].map((m) => m[1]);

function link(address) {
  try {
    const url = new URL(address), host = url.hostname, where = url.pathname.toLowerCase();
    return url.protocol === 'https:' && !url.username && (host === 'iosvn.com.vn' || host.endsWith('.iosvn.com.vn') || (host === 'github.com' && where.startsWith('/iosvnnews/')) || (host === 't.me' && /^\/ioscrackvn(\/|$)/.test(where)));
  } catch { return false; }
}
function problems(data, known = { switches: switches(), pages: pages() }) {
  const bad = [], say = (text) => bad.push(text);
  const isText = (value, most) => typeof value === 'string' && value.trim() && value.length <= most;
  const version = (value) => typeof value === 'string' && /^\d+(\.\d+){1,3}$/.test(value);
  const day = (value) => typeof value === 'string' && (/^\d{2}-\d{2}$/.test(value) ? !Number.isNaN(Date.parse(`2028-${value}`)) : /^\d{4}-\d{2}-\d{2}$/.test(value) && !Number.isNaN(Date.parse(value)));
  const dates = (one, name, needed) => {
    for (const key of ['tu', 'den']) if ((one[key] !== undefined || needed) && !day(one[key])) say(`${name}: "${key}" phải là ngày kiểu 2027-01-20 hoặc 01-20`);
    if (day(one.tu) && day(one.den)) { if (one.tu.length !== one.den.length) say(`${name}: "tu" và "den" phải cùng kiểu ngày`); else if (one.tu.length === 10 && one.tu > one.den) say(`${name}: "tu" sau "den"`); }
  };
  if (!data || typeof data !== 'object' || Array.isArray(data)) return ['Không phải một đối tượng JSON'];
  const allowed = ['app', 'so', 'ban_moi', 'thong_bao', 'bao_loi', 'tat', 'mua', 'bieu_tuong', 'hoi_dap'];
  for (const key of Object.keys(data)) if (!allowed.includes(key)) say(`Mục lạ "${key}", app không đọc`);
  if (data.app !== 'zalo') say('"app" phải là "zalo"');
  if (!Number.isSafeInteger(data.so) || data.so < 1) say('"so" phải là số nguyên từ 1');
  const list = (key) => { if (data[key] === undefined || data[key] === null) return []; if (!Array.isArray(data[key]) || data[key].some((one) => !one || typeof one !== 'object')) { say(`"${key}" phải là danh sách`); return []; } return data[key]; };
  if (data.ban_moi) {
    if (!version(data.ban_moi.ban)) say('ban_moi: "ban" phải kiểu 3.36.0');
    if (!Array.isArray(data.ban_moi.moi) || data.ban_moi.moi.some((line) => !isText(line, 200))) say('ban_moi: "moi" phải là danh sách câu ngắn dưới 200 chữ');
    if (!link(data.ban_moi.link)) say('ban_moi: "link" phải là trang của iOSVN');
  }
  if (data.thong_bao) { if (!isText(data.thong_bao.chu, 400)) say('thong_bao: thiếu "chu" (dưới 400 chữ)'); if (!data.thong_bao.den) say('thong_bao: cần "den" để tự hết hạn'); dates(data.thong_bao, 'thong_bao'); }
  if (data.bao_loi && !(link(data.bao_loi) && new URL(data.bao_loi).hostname.endsWith('iosvn.com.vn'))) say('"bao_loi" phải là địa chỉ https trên iosvn.com.vn');
  for (const one of list('tat')) {
    if (!known.switches.includes(one.khoa)) say(`tat: không có công tắc "${one.khoa}". Dùng được: ${known.switches.join(', ')}`);
    if (!version(one.den)) say(`tat ${one.khoa}: cần "den" là bản cuối còn lỗi, để bản sửa tự bật lại`);
    if (one.tu !== undefined && !version(one.tu)) say(`tat ${one.khoa}: "tu" phải kiểu 3.35.90`);
    if (!isText(one.ly_do, 200)) say(`tat ${one.khoa}: cần "ly_do" để người dùng biết vì sao`);
  }
  for (const one of list('mua')) { if (!['12', '13'].includes(one.bo)) say('mua: "bo" phải là "12" (Tết) hoặc "13" (Noel)'); dates(one, 'mua', true); }
  for (const one of list('bieu_tuong')) { if (!/^PV_[A-Za-z0-9_]+$/.test(one.tep || '')) say(`bieu_tuong: tên tệp "${one.tep}" không đúng`); if (one.ten !== undefined && !isText(one.ten, 40)) say(`bieu_tuong ${one.tep}: "ten" quá dài`); dates(one, `bieu_tuong ${one.tep}`); }
  const seen = new Set();
  for (const one of list('hoi_dap')) {
    const name = `hoi_dap "${one.id}"`;
    if (!/^[a-z0-9-]{2,40}$/.test(one.id || '')) say(`${name}: "id" chỉ gồm chữ thường, số, gạch nối`);
    if (seen.has(one.id)) say(`${name}: trùng id`); seen.add(one.id);
    if (!isText(one.hoi, 140)) say(`${name}: "hoi" trống hoặc quá 140 chữ`);
    if (!isText(one.dap, 1500)) say(`${name}: "dap" trống hoặc quá 1500 chữ`);
    if (one.tu_khoa !== undefined && (!Array.isArray(one.tu_khoa) || one.tu_khoa.some((word) => !isText(word, 60)))) say(`${name}: "tu_khoa" phải là danh sách từ`);
    if (one.trang !== undefined && !known.pages.includes(one.trang)) say(`${name}: không có trang "${one.trang}". Dùng được: ${known.pages.join(', ')}`);
    if (one.nhom !== undefined && !isText(one.nhom, 40)) say(`${name}: "nhom" quá dài`);
    if (one.nut !== undefined && !isText(one.nut, 40)) say(`${name}: "nut" quá dài`);
  }
  if (Buffer.byteLength(JSON.stringify(data)) > 400 * 1024) say('Nội dung nặng quá 400 KB');
  return bad;
}
const point = (key) => { const jwk = crypto.createPublicKey(key).export({ format: 'jwk' }); return `04${Buffer.from(jwk.x, 'base64url').toString('hex')}${Buffer.from(jwk.y, 'base64url').toString('hex')}`; };
const seal = (data, key) => { const json = Buffer.from(JSON.stringify(data)); return Buffer.concat([Buffer.from(`iOSVN1 ${crypto.sign('sha256', json, key).toString('base64')}\n`), json]); };
function unseal(file, hex) {
  const at = file.indexOf(10), head = file.subarray(0, at).toString(), json = file.subarray(at + 1), raw = Buffer.from(hex, 'hex');
  if (at < 0 || !head.startsWith('iOSVN1 ') || raw.length !== 65) return null;
  const key = crypto.createPublicKey({ format: 'jwk', key: { kty: 'EC', crv: 'P-256', x: raw.subarray(1, 33).toString('base64url'), y: raw.subarray(33).toString('base64url') } });
  return crypto.verify('sha256', json, key, Buffer.from(head.slice(7), 'base64')) ? JSON.parse(json) : null;
}
const embedded = () => (/#define PV_REMOTE_KEY @"([0-9a-f]*)"/.exec(read(FILES.header)) || [])[1] || '';
const stop = (text) => { console.error(text); process.exit(1); };
function load() {
  let data;
  try { data = JSON.parse(read(FILES.content)); } catch (error) { stop(`noi-dung.json viết sai: ${error.message}`); }
  const bad = problems(data);
  if (bad.length) stop(`Chưa ký, cần sửa noi-dung.json:\n${bad.map((one) => `  • ${one}`).join('\n')}`);
  return data;
}

const work = {
  'tao-khoa'() {
    if (fs.existsSync(FILES.key)) stop(`Đã có khoá ở ${FILES.key}. Không tạo đè, vì IPA đã phát hành chỉ nhận khoá đó.`);
    if (embedded()) stop('Mã nguồn đã gắn một khoá công khai khác. Chép lại tệp khoá cũ vào máy này thay vì tạo mới.');
    const { privateKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
    fs.mkdirSync(path.dirname(FILES.key), { recursive: true, mode: 0o700 });
    fs.writeFileSync(FILES.key, privateKey.export({ type: 'pkcs8', format: 'pem' }), { mode: 0o600, flag: 'wx' });
    fs.writeFileSync(FILES.header, read(FILES.header).replace(/#define PV_REMOTE_KEY @"[^"]*"/, `#define PV_REMOTE_KEY @"${point(privateKey)}"`));
    console.log(`Đã tạo khoá: ${FILES.key}\nChép tệp này ra USB cất đi. Đừng gửi cho ai, đừng đưa lên GitHub.\nPhần công khai đã ghi vào PVRemoteKey.h. Tiếp theo: node remote/ky.js ky, rồi dựng IPA.`);
  },
  ky() {
    const data = load();
    if (!fs.existsSync(FILES.key)) stop(`Chưa có khoá ở ${FILES.key}. Lần đầu thì chạy: node remote/ky.js tao-khoa`);
    const key = crypto.createPrivateKey(read(FILES.key));
    if (point(key) !== embedded()) stop('Khoá trên máy này không khớp khoá trong PVRemoteKey.h, app sẽ không nhận. Chưa ký.');
    const old = fs.existsSync(FILES.signed) ? unseal(fs.readFileSync(FILES.signed), embedded()) : null;
    if (old && JSON.stringify({ ...old, so: 0 }) === JSON.stringify({ ...data, so: 0 })) return console.log(`Không có gì mới, vẫn là số ${old.so}.`);
    data.so = Math.max(data.so, old ? old.so + 1 : 1);          // app chỉ nhận số lớn hơn số đang có
    const file = seal(data, key);
    if (!unseal(file, embedded())) stop('Ký xong kiểm lại không đúng. Chưa ghi gì.');
    fs.writeFileSync(FILES.content, `${JSON.stringify(data, null, 2)}\n`);
    fs.writeFileSync(FILES.signed, file);
    console.log(`Đã ký nội dung số ${data.so}: ${data.hoi_dap?.length || 0} câu hỏi, bản mới ${data.ban_moi?.ban || 'không'}, đang tắt ${(data.tat || []).map((one) => one.khoa).join(', ') || 'không gì'}.\nĐẩy remote/noi-dung.json và remote/zalo.txt lên nhánh main là máy người dùng tự nhận trong vài giờ.`);
  },
  'kiem-tra'() {
    const data = load(), hex = embedded(), made = fs.existsSync(FILES.signed) && hex ? unseal(fs.readFileSync(FILES.signed), hex) : null;
    console.log(`noi-dung.json đúng, số ${data.so}, ${data.hoi_dap?.length || 0} câu hỏi.`);
    if (!hex) return console.log('Chưa tạo khoá.');
    if (!made) stop('zalo.txt chưa có hoặc sai chữ ký.');
    if (JSON.stringify(made) !== JSON.stringify(data)) stop('noi-dung.json đã sửa mà chưa ký lại.');
    console.log(`zalo.txt đúng chữ ký, số ${made.so}.`);
  },
};
if (require.main === module) { const run = work[process.argv[2]]; if (!run) stop('Dùng: node remote/ky.js tao-khoa | ky | kiem-tra'); run(); }
module.exports = { problems, point, seal, unseal, switches, pages, link };
