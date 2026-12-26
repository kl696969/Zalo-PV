'use strict';
// Files for RemoteCheck.m: signed well, changed afterwards, signed by somebody else. A key made for this run only.
const fs = require('node:fs'), path = require('node:path'), crypto = require('node:crypto'), { seal, point } = require('../remote/ky.js');
const dir = process.argv[2], key = () => crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' }).privateKey, mine = key(), data = { app: 'zalo', so: 7, hoi_dap: [{ hoi: 'Tiếng Việt có dấu?', dap: 'Có.' }] };
const put = (name, body) => fs.writeFileSync(path.join(dir, name), body), good = seal(data, mine);
put('good.txt', good); put('changed.txt', Buffer.from(good.toString().replace('"so":7', '"so":8'))); put('other.txt', seal(data, key())); put('wrongapp.txt', seal({ ...data, app: 'fb' }, mine));
put('cut.txt', good.subarray(0, good.length - 3)); put('junk.txt', '404: Not Found, nothing here at all\n{}');
put('PVRemoteKey.h', `#define PV_REMOTE_KEY @"${point(mine)}"\n`);
