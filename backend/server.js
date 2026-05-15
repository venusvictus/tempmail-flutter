const express = require('express');
const cors = require('cors');
const { Pool } = require('pg');
const { v4: uuidv4 } = require('uuid');
require('dotenv').config();

const app = express();
app.use(cors());
app.use(express.json());

// ── Database pool (Neon) ─────────────────────────────────
const pool = new Pool({
  connectionString: process.env.DATABASE_URL,
  ssl: { require: true }
});

// ── Create tables if not exist (run once on startup) ─────
(async () => {
  await pool.query(`
    CREATE TABLE IF NOT EXISTS messages (
      id UUID PRIMARY KEY,
      to_addr TEXT NOT NULL,
      from_addr TEXT NOT NULL,
      subject TEXT DEFAULT '',
      body TEXT DEFAULT '',
      received_at BIGINT NOT NULL,
      is_read BOOLEAN DEFAULT FALSE,
      message_id TEXT UNIQUE,
      otp_code TEXT,
      otp_detected BOOLEAN DEFAULT FALSE
    );
    CREATE INDEX IF NOT EXISTS idx_messages_to_addr ON messages(to_addr, received_at DESC);
  `);
})();

// ── Domains (use your 19 domains) ─────────────────────────
const DOMAINS = process.env.DOMAINS?.split(',') || ['example.com'];

// ── Helper: generate email address ────────────────────────
function generateEmail() {
  const domain = DOMAINS[Math.floor(Math.random() * DOMAINS.length)];
  const localPart = Math.random().toString(36).substring(2, 14);
  return `${localPart}@${domain}`;
}

// ── Webhook endpoint (Cloudflare forwards emails here) ────
app.post('/webhook', async (req, res) => {
  const { to, from, subject, text, html } = req.body || {};
  if (!to || !from) return res.status(400).send('Bad request');
  const body = (text || html || '').trim();
  const msgId = req.body['Message-ID'] || uuidv4(); // Cloudflare may not send Message-ID
  try {
    await pool.query(
      `INSERT INTO messages (id, to_addr, from_addr, subject, body, received_at, message_id)
       VALUES ($1,$2,$3,$4,$5,$6,$7)
       ON CONFLICT (message_id) DO NOTHING`,
      [uuidv4(), to, from, subject, body, Date.now(), msgId]
    );
    res.send('OK');
  } catch (e) {
    console.error(e);
    res.status(500).send('Error');
  }
});

// ── API: get status / current email (in‑memory session) ───
const sessions = {};
app.get('/api/status', (req, res) => {
  const token = req.headers['x-session-token'];
  if (token && sessions[token]) {
    res.json({ email: sessions[token].email });
  } else {
    res.json({ email: null });
  }
});

// ── API: create new address ───────────────────────────────
app.post('/api/new', (req, res) => {
  const token = uuidv4();
  const email = generateEmail();
  sessions[token] = { email };
  res.json({ success: true, email, token });
});

// ── API: get inbox messages ──────────────────────────────
app.get('/api/inbox', async (req, res) => {
  const token = req.headers['x-session-token'];
  if (!token || !sessions[token]) return res.status(400).json({ error: 'No active session' });
  const { email } = sessions[token];
  try {
    const result = await pool.query(
      `SELECT id, from_addr, subject, received_at, is_read, otp_code, otp_detected
       FROM messages WHERE to_addr = $1
       ORDER BY received_at DESC LIMIT 200`, [email]
    );
    const messages = result.rows.map(r => ({
      id: r.id,
      from: r.from_addr,
      subject: r.subject,
      timestamp: r.received_at,
      read: r.is_read,
      otp_code: r.otp_code,
      otp_detected: r.otp_detected
    }));
    res.json({ messages });
  } catch (e) {
    res.status(500).json({ error: e.message });
  }
});

// ── API: get single message ──────────────────────────────
app.get('/api/message/:id', async (req, res) => {
  const token = req.headers['x-session-token'];
  if (!token || !sessions[token]) return res.status(400).json({ error: 'No session' });
  try {
    const result = await pool.query(`SELECT * FROM messages WHERE id = $1`, [req.params.id]);
    if (result.rows.length === 0) return res.status(404).json({ error: 'Not found' });
    const m = result.rows[0];
    res.json({
      from: m.from_addr,
      subject: m.subject,
      body: m.body,
      date: m.received_at,
      otp_code: m.otp_code,
      otp_detected: m.otp_detected
    });
  } catch (e) {
    res.status(500).json({ error: e.message });
  }
});

// ── API: delete message ─────────────────────────────────
app.post('/api/delete/:id', async (req, res) => {
  try {
    await pool.query(`DELETE FROM messages WHERE id = $1`, [req.params.id]);
    res.json({ success: true });
  } catch (e) {
    res.status(500).json({ error: e.message });
  }
});

// ── API: delete all messages for session's address ────────
app.post('/api/delete_all', async (req, res) => {
  const token = req.headers['x-session-token'];
  if (!token || !sessions[token]) return res.status(400).json({ error: 'No session' });
  try {
    await pool.query(`DELETE FROM messages WHERE to_addr = $1`, [sessions[token].email]);
    res.json({ success: true });
  } catch (e) {
    res.status(500).json({ error: e.message });
  }
});

// ── Health check ──────────────────────────────────────────
app.get('/health', (req, res) => res.json({ status: 'ok' }));

const port = process.env.PORT || 8080;
app.listen(port, () => console.log(`Backend running on port ${port}`));