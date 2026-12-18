const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const path = require('path');

process.env.DB_SERVER ||= 'localhost';
process.env.DB_PORT ||= '1433';
process.env.DB_NAME ||= 'lodge_test';
process.env.DB_USER ||= 'sa';
process.env.DB_PASSWORD ||= 'test';
process.env.JWT_SECRET ||= 'a'.repeat(40);
process.env.UPLOAD_ROOT ||= path.join(require('os').tmpdir(), 'lms-test-uploads');

// A stand-in for SQL Server holding one user and the token table. It has to be
// in place before the auth service takes its own copy of getPool.
const connection = require('../src/config/connection');
const user = {
  id: '7',
  lodge_id: '1',
  name: 'Desk',
  role: 'RECEPTION',
  is_active: true,
  password_hash: require('bcryptjs').hashSync('right-password', 4),
};
const tokens = new Map(); // hash -> { userId, expired }

connection.getPool = async () => ({
  request() {
    const p = {};
    const req = {
      input(name, _type, value) {
        p[name] = value;
        return req;
      },
      async query(q) {
        if (q.includes('INSERT INTO dbo.refresh_tokens')) {
          tokens.set(p.hash, { userId: p.userId, expired: false });
        } else if (q.includes('UPDATE dbo.refresh_tokens')) {
          const row = tokens.get(p.hash);
          return { recordset: row && !row.expired ? [{ user_id: row.userId }] : [] };
        } else if (q.includes('DELETE FROM dbo.refresh_tokens WHERE token_hash')) {
          tokens.delete(p.hash);
        } else if (q.includes('SELECT') && q.includes('FROM dbo.users')) {
          return { recordset: [user] };
        }
        return { recordset: [] };
      },
    };
    return req;
  },
});

const request = require('supertest');
const app = require('../src/app');

const credentials = { identifier: '9876543210', password: 'right-password' };
const login = (headers = {}) => request(app).post('/auth/login').set(headers).send(credentials);
const refresh = (refreshToken) => request(app).post('/auth/refresh').send({ refreshToken });

test('the web gets no refresh token', async () => {
  const res = await login();
  assert.strictEqual(res.status, 200);
  assert.ok(res.body.token);
  assert.strictEqual(res.body.refreshToken, undefined);
  assert.strictEqual(tokens.size, 0);
});

test('the app can renew with its refresh token until logout', async () => {
  const { body } = await login({ 'X-Client': 'app' });
  assert.ok(body.refreshToken);
  assert.ok(!tokens.has(body.refreshToken), 'only the hash is stored');

  const renewed = await refresh(body.refreshToken);
  assert.strictEqual(renewed.status, 200);
  assert.ok(renewed.body.token);
  // Not rotated: the same one works again.
  assert.strictEqual((await refresh(body.refreshToken)).status, 200);

  const out = await request(app).post('/auth/logout').send({ refreshToken: body.refreshToken });
  assert.strictEqual(out.status, 204);
  assert.strictEqual((await refresh(body.refreshToken)).status, 401);
});

test('an unknown, deactivated or expired session is refused', async () => {
  const { body } = await login({ 'X-Client': 'app' });
  assert.strictEqual((await refresh('f'.repeat(64))).status, 401);

  user.is_active = false;
  assert.strictEqual((await refresh(body.refreshToken)).status, 401);
  user.is_active = true;

  for (const row of tokens.values()) row.expired = true;
  assert.strictEqual((await refresh(body.refreshToken)).status, 401);
});

test('with neither token, refresh is still refused', async () => {
  assert.strictEqual((await request(app).post('/auth/refresh')).status, 401);
});

test('every password write also ends the stay-signed-in sessions', () => {
  for (const file of ['auth/auth.service.js', 'me/me.service.js', 'staff/staff.service.js']) {
    const src = fs.readFileSync(path.join(__dirname, '../src/modules', file), 'utf8');
    assert.match(src, /SET password_hash[\s\S]{0,160}DELETE FROM dbo\.refresh_tokens WHERE user_id/, file);
  }
});
