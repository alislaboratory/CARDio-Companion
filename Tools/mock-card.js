#!/usr/bin/env node
// A pretend CARDio card, for trying the app without the PCB (e.g. in the
// iOS Simulator). Speaks the same WebSocket protocol as the firmware and
// advertises itself with Bonjour so the app finds it by itself.
//
//   node Tools/mock-card.js [port]        default port 8080
//
// It loops: idle -> thumb on (acquiring) -> live for 25 s -> readout -> idle.
// Commands from the app (demo, readout, wifi, forget, reboot) are logged, and
// demo/wifi are acted on.

const http = require("http");
const crypto = require("crypto");
const { spawn } = require("child_process");

const port = Number(process.argv[2]) || 8080;
const name = "CARDio-MOCK";
const started = Date.now();
const clients = new Set();

let saved = "";
let demoBpm = 0;
let phaseStart = Date.now();
let phase = "idle"; // idle, acquiring, live, readout
let lastBeat = Date.now();
let baseBpm = 68;

const info = (t) => JSON.stringify({
  t, fw: "mock", name, host: "cardio-mock", link: saved ? "station" : "ap", ssid: saved || name, saved,
  ip: "127.0.0.1", rssi: saved ? -52 : 0, rate: 100, up: Math.round((Date.now() - started) / 1000),
});

function sendText(socket, text) {
  const payload = Buffer.from(text);
  const header = payload.length < 126
    ? Buffer.from([0x81, payload.length])
    : Buffer.from([0x81, 126, payload.length >> 8, payload.length & 0xff]);
  socket.write(Buffer.concat([header, payload]));
}

function broadcast(text) { for (const c of clients) sendText(c, text); }

function onCommand(message) {
  console.log("app ->", JSON.stringify(message));
  if (message.cmd === "demo") demoBpm = message.bpm >= 35 ? message.bpm : 0;
  if (message.cmd === "wifi") {
    setTimeout(() => {
      const ok = message.pass !== "wrong";
      if (ok) saved = message.ssid;
      broadcast(JSON.stringify(ok
        ? { t: "wifi", ok: true, ssid: message.ssid, ip: "192.168.1.77" }
        : { t: "wifi", ok: false, ssid: message.ssid, reason: "could not join the network" }));
    }, 2000);
  }
  if (message.cmd === "forget") saved = "";
}

// Minimal WebSocket frame reader: small, masked, single-frame text messages.
function onData(socket, buffer) {
  while (buffer.length >= 6) {
    const opcode = buffer[0] & 0x0f;
    let length = buffer[1] & 0x7f;
    let offset = 2;
    if (length === 126) { length = buffer.readUInt16BE(2); offset = 4; }
    if (buffer.length < offset + 4 + length) break;
    const mask = buffer.subarray(offset, offset + 4);
    const payload = Buffer.from(buffer.subarray(offset + 4, offset + 4 + length));
    for (let i = 0; i < payload.length; i++) payload[i] ^= mask[i % 4];
    buffer = buffer.subarray(offset + 4 + length);
    if (opcode === 0x8) { socket.end(); return; }
    if (opcode === 0x9) socket.write(Buffer.concat([Buffer.from([0x8a, payload.length]), payload]));
    if (opcode === 0x1) { try { onCommand(JSON.parse(payload.toString())); } catch {} }
  }
}

const server = http.createServer((req, res) => {
  if (req.url === "/api/status") { res.writeHead(200, { "Content-Type": "application/json" }); res.end(info("status")); return; }
  res.writeHead(200, { "Content-Type": "text/plain" });
  res.end("Mock CARDio card. Connect the app to this address.\n");
});

server.on("upgrade", (req, socket) => {
  if (req.url !== "/ws") { socket.destroy(); return; }
  const accept = crypto.createHash("sha1")
    .update(req.headers["sec-websocket-key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest("base64");
  socket.write("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n" +
    `Sec-WebSocket-Accept: ${accept}\r\n\r\n`);
  clients.add(socket);
  console.log("app connected");
  sendText(socket, info("hello"));
  socket.on("data", (data) => onData(socket, data));
  const gone = () => { if (clients.delete(socket)) console.log("app disconnected"); };
  socket.on("close", gone);
  socket.on("error", gone);
});

// The pulse wave: a systolic peak and the smaller dicrotic bump.
function wave(phase01) {
  const a = (phase01 - 0.18) / 0.07, b = (phase01 - 0.46) / 0.11;
  return 1200 * (Math.exp(-a * a) + 0.35 * Math.exp(-b * b)) - 400;
}

setInterval(() => {
  const now = Date.now();
  const elapsed = (now - phaseStart) / 1000;
  const next = (p) => { phase = p; phaseStart = now; };
  if (demoBpm === 0) {
    if (phase === "idle" && elapsed > 4) { next("acquiring"); baseBpm = 60 + Math.random() * 30; lastBeat = now; }
    else if (phase === "acquiring" && elapsed > 5) next("live");
    else if (phase === "live" && elapsed > 25) next("readout");
    else if (phase === "readout" && elapsed > 4) next("idle");
  }

  const measuring = demoBpm > 0 || phase === "acquiring" || phase === "live";
  // Breathing makes a real heart speed up and slow down a little.
  const bpm = demoBpm > 0 ? demoBpm : baseBpm + 4 * Math.sin(now / 2500);
  const ibi = 60000 / bpm;
  let beat = 0;
  if (measuring && now - lastBeat >= ibi) { beat = Math.round(now - lastBeat); lastBeat = now; }

  const w = [];
  for (let i = 3; i >= 0; i--) {
    const t = now - i * 10 - lastBeat;
    w.push(measuring ? Math.round(wave(((t % ibi) + ibi) % ibi / ibi) + (Math.random() - 0.5) * 30) : 0);
  }
  const locked = demoBpm > 0 || phase === "live";
  broadcast(JSON.stringify({
    t: "d", ms: now - started,
    st: demoBpm > 0 ? "demo" : phase,
    f: measuring ? 1 : 0, lk: locked ? 1 : 0,
    bpm: locked || phase === "readout" ? Number(bpm.toFixed(1)) : 0,
    spo2: locked && (demoBpm > 0 || elapsed > 4) ? Number((97.5 + Math.sin(now / 4000)).toFixed(1)) : 0,
    pi: measuring ? 1.4 : 0,
    pr: phase === "acquiring" ? Math.min(1, elapsed / 5) : locked ? 1 : 0,
    ibi: locked ? beat : 0, w,
  }));
}, 40);

setInterval(() => broadcast(info("info")), 5000);

server.listen(port, () => {
  console.log(`Mock card on port ${port}. In the app: Card tab > address "localhost:${port}" (simulator) or this Mac's IP.`);
  const advert = spawn("dns-sd", ["-R", name, "_cardio._tcp", "local", String(port), `name=${name}`, "fw=mock"], { stdio: "ignore" });
  advert.on("error", () => console.log("(dns-sd not available: no Bonjour advert, type the address in the app)"));
  process.on("exit", () => advert.kill());
  process.on("SIGINT", () => process.exit(0));
});
