const state = {
  rooms: [],
  roomTypes: [],
  guests: [],
  bookings: [],
  freeFilterIds: null,
  freeFilterSums: {},
};

const fmtMoney = (n) => `${Number(n || 0).toLocaleString("ru-RU")} so'm`;
const todayStr = (offsetDays = 0) => {
  const d = new Date();
  d.setDate(d.getDate() + offsetDays);
  return d.toISOString().slice(0, 10);
};

function toast(msg, type = "info") {
  const el = document.createElement("div");
  el.className = `toast ${type}`;
  el.textContent = msg;
  document.getElementById("toastContainer").appendChild(el);
  setTimeout(() => el.remove(), 4200);
}

async function api(url, options = {}) {
  const res = await fetch(url, {
    headers: { "Content-Type": "application/json", ...(options.headers || {}) },
    ...options,
  });
  let data = null;
  try {
    data = await res.json();
  } catch {
    // ignore empty body
  }
  if (!res.ok) {
    throw new Error(data?.detail || `HTTP xato (${res.status})`);
  }
  return data;
}

function escapeHtml(s) {
  return String(s ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}

function statusBadge(holat) {
  if (holat === "Bo'sh") return `<span class="badge badge-free">Bo'sh</span>`;
  if (holat === "Band") return `<span class="badge badge-busy">Band</span>`;
  if (holat === "Ta'mirda") return `<span class="badge badge-repair">Ta'mirda</span>`;
  if (holat === "Faol") return `<span class="badge badge-busy">Faol</span>`;
  if (holat === "Yakunlangan") return `<span class="badge badge-done">Yakunlangan</span>`;
  if (holat === "Bekor qilingan") return `<span class="badge badge-cancel">Bekor qilingan</span>`;
  return `<span class="badge">${escapeHtml(holat)}</span>`;
}

function openModal(id) {
  document.getElementById(id).classList.remove("hidden");
}
function closeModal(id) {
  document.getElementById(id).classList.add("hidden");
}

// ---------------------------------------------------------------------
// Initial load & health
// ---------------------------------------------------------------------
async function checkHealth() {
  const pill = document.getElementById("dbStatus");
  try {
    const data = await api("/api/health");
    pill.textContent = `● ${data.database} ulangan`;
    pill.className = "status-pill status-ok";
  } catch (err) {
    pill.textContent = "● Baza ulanmagan";
    pill.className = "status-pill status-err";
    toast(err.message, "error");
  }
}

async function refreshAll() {
  await Promise.all([
    loadRoomTypes(),
    loadRooms(),
    loadGuests(),
    loadBookings(),
    loadReports(),
    loadPayments(),
  ]);
}

// ---------------------------------------------------------------------
// Room map
// ---------------------------------------------------------------------
async function loadRoomTypes() {
  state.roomTypes = await api("/api/xona-turlari");
  const select = document.getElementById("filterType");
  const prev = select.value;
  select.innerHTML = `<option value="">Barchasi</option>` +
    state.roomTypes.map((t) => `<option value="${escapeHtml(t.nomi)}">${escapeHtml(t.nomi)}</option>`).join("");
  select.value = prev;
}

async function loadRooms() {
  state.rooms = await api("/api/xonalar");
  renderRoomMap();
}

function renderRoomMap() {
  const floorFilter = document.getElementById("filterFloor").value;
  const statusFilter = document.getElementById("filterStatus").value;
  const typeFilter = document.getElementById("filterType").value;

  const filtered = state.rooms.filter((r) => {
    if (floorFilter && String(r.qavat) !== floorFilter) return false;
    if (statusFilter && r.holat !== statusFilter) return false;
    if (typeFilter && r.xona_turi !== typeFilter) return false;
    if (state.freeFilterIds && !state.freeFilterIds.has(r.xona_id)) return false;
    return true;
  });

  const container = document.getElementById("roomMapContainer");
  if (!filtered.length) {
    container.innerHTML = `<div class="floor-card"><p class="empty-msg">Filtrga mos xona topilmadi.</p></div>`;
    return;
  }

  const byFloor = {};
  filtered.forEach((r) => {
    (byFloor[r.qavat] ||= []).push(r);
  });

  container.innerHTML = Object.keys(byFloor)
    .sort((a, b) => Number(a) - Number(b))
    .map((floor) => {
      const list = byFloor[floor];
      const freeCnt = list.filter((x) => x.holat === "Bo'sh").length;
      const busyCnt = list.filter((x) => x.holat === "Band").length;
      const tiles = list
        .map((r) => {
          const cls = r.holat === "Bo'sh" ? "free" : r.holat === "Band" ? "busy" : "repair";
          const extraSum = state.freeFilterSums[r.xona_id];
          return `
            <button type="button" class="room-tile ${cls}" data-room-id="${r.xona_id}">
              <div class="room-top">
                <span class="room-num">${escapeHtml(r.xona_raqami)}</span>
                ${statusBadge(r.holat)}
              </div>
              <div class="room-type">${escapeHtml(r.xona_turi)} · ${r.sigim} kishi</div>
              <div class="room-price">${fmtMoney(r.kunlik_narx)} / kun</div>
              ${extraSum ? `<div class="room-price"><strong>Oraliq narxi: ${fmtMoney(extraSum)}</strong></div>` : ""}
              ${r.hozirgi_mehmon
                ? `<div class="room-guest">${escapeHtml(r.hozirgi_mehmon)}<br><small>${r.kirish_sana} → ${r.chiqish_sana}</small></div>`
                : ""}
            </button>
          `;
        })
        .join("");

      return `
        <div class="floor-card">
          <div class="floor-header">
            <h2>${floor}-qavat</h2>
            <span class="floor-stats">Ko'rsatilgan: ${list.length} · Bo'sh: ${freeCnt} · Band: ${busyCnt}</span>
          </div>
          <div class="room-grid">${tiles}</div>
        </div>
      `;
    })
    .join("");

  container.querySelectorAll(".room-tile").forEach((btn) => {
    btn.addEventListener("click", () => showRoomModal(Number(btn.dataset.roomId)));
  });
}

function showRoomModal(roomId) {
  const r = state.rooms.find((x) => x.xona_id === roomId);
  if (!r) return;
  document.getElementById("roomModalTitle").textContent = `${r.xona_raqami}-xona (${r.qavat}-qavat)`;
  const body = document.getElementById("roomModalBody");
  body.innerHTML = `
    <dl class="detail-list">
      <dt>Holati</dt><dd>${statusBadge(r.holat)}</dd>
      <dt>Xona turi</dt><dd>${escapeHtml(r.xona_turi)}</dd>
      <dt>Kunlik narx</dt><dd>${fmtMoney(r.kunlik_narx)}</dd>
      <dt>Sig'imi</dt><dd>${r.sigim} kishi</dd>
      ${r.hozirgi_mehmon ? `
        <dt>Mehmon</dt><dd>${escapeHtml(r.hozirgi_mehmon)}</dd>
        <dt>Sanalar</dt><dd>${r.kirish_sana} → ${r.chiqish_sana}</dd>
        <dt>Bron #</dt><dd>#${r.bron_id}</dd>
      ` : ""}
    </dl>
    <div class="detail-actions">
      ${r.holat !== "Ta'mirda" ? `<button class="btn btn-primary" id="rmBook">Bron qilish</button>` : ""}
      ${r.holat === "Bo'sh" ? `<button class="btn btn-secondary" id="rmRepair">Ta'mirga o'tkazish</button>` : ""}
      ${r.holat === "Ta'mirda" ? `<button class="btn btn-success" id="rmUnrepair">Ta'mirdan chiqarish</button>` : ""}
      ${r.bron_id ? `<button class="btn btn-ghost" id="rmPay">To'lov qo'shish</button>` : ""}
    </div>
  `;

  body.querySelector("#rmBook")?.addEventListener("click", () => {
    closeModal("roomModal");
    openBookingModal(r.xona_id);
  });
  body.querySelector("#rmRepair")?.addEventListener("click", async () => {
    try {
      await api(`/api/xonalar/${r.xona_id}/holat`, {
        method: "PATCH",
        body: JSON.stringify({ holat: "Ta'mirda" }),
      });
      toast(`${r.xona_raqami}-xona ta'mirga o'tkazildi.`, "success");
      closeModal("roomModal");
      await Promise.all([loadRooms(), loadReports()]);
    } catch (err) {
      toast(err.message, "error");
    }
  });
  body.querySelector("#rmUnrepair")?.addEventListener("click", async () => {
    try {
      await api(`/api/xonalar/${r.xona_id}/holat`, {
        method: "PATCH",
        body: JSON.stringify({ holat: "Bo'sh" }),
      });
      toast(`${r.xona_raqami}-xona bo'shatildi.`, "success");
      closeModal("roomModal");
      await Promise.all([loadRooms(), loadReports()]);
    } catch (err) {
      toast(err.message, "error");
    }
  });
  body.querySelector("#rmPay")?.addEventListener("click", () => {
    closeModal("roomModal");
    openPaymentModal(r.bron_id);
  });

  openModal("roomModal");
}

// ---------------------------------------------------------------------
// Bookings
// ---------------------------------------------------------------------
async function loadBookings() {
  const holat = document.getElementById("bookingStatusFilter").value;
  const q = document.getElementById("bookingSearch").value.trim();
  const params = new URLSearchParams();
  if (holat) params.set("holat", holat);
  if (q) params.set("q", q);
  state.bookings = await api(`/api/bronlar?${params.toString()}`);
  renderBookings();
}

function renderBookings() {
  const body = document.getElementById("bookingsBody");
  if (!state.bookings.length) {
    body.innerHTML = `<tr><td colspan="11" class="empty-msg">Bronlar topilmadi.</td></tr>`;
    return;
  }
  body.innerHTML = state.bookings
    .map(
      (b) => `
      <tr>
        <td>#${b.bron_id}</td>
        <td><strong>${escapeHtml(b.mehmon)}</strong></td>
        <td>${escapeHtml(b.xona)} <small style="color:var(--muted)">(${escapeHtml(b.xona_turi)})</small></td>
        <td>${b.kirish_sana}</td>
        <td>${b.chiqish_sana}</td>
        <td>${b.kunlar}</td>
        <td>${fmtMoney(b.jami_summa)}</td>
        <td>${fmtMoney(b.tolangan)}</td>
        <td style="color:${Number(b.qarz) > 0 && b.holat !== "Bekor qilingan" ? "var(--danger)" : "inherit"};font-weight:600">${fmtMoney(b.qarz)}</td>
        <td>${statusBadge(b.holat)}</td>
        <td class="actions-cell">
          ${b.holat === "Faol" ? `
            <button class="btn btn-sm btn-success" data-act="finish" data-id="${b.bron_id}">Yakunlash</button>
            <button class="btn btn-sm btn-secondary" data-act="move" data-id="${b.bron_id}" data-xona="${b.xona_id}">Ko'chirish</button>
            <button class="btn btn-sm btn-ghost" data-act="pay" data-id="${b.bron_id}">To'lov</button>
            <button class="btn btn-sm btn-danger" data-act="cancel" data-id="${b.bron_id}">Bekor</button>
          ` : `
            <button class="btn btn-sm btn-danger" data-act="del" data-id="${b.bron_id}">O'chirish</button>
          `}
        </td>
      </tr>`
    )
    .join("");

  body.querySelectorAll("button[data-act]").forEach((btn) => {
    btn.addEventListener("click", async () => {
      const id = Number(btn.dataset.id);
      const act = btn.dataset.act;
      try {
        if (act === "finish") {
          await api(`/api/bronlar/${id}`, { method: "PATCH", body: JSON.stringify({ holat: "Yakunlangan" }) });
          toast(`Bron #${id} yakunlandi.`, "success");
          await refreshAll();
        } else if (act === "cancel") {
          if (!confirm(`Bron #${id} bekor qilinsinmi?`)) return;
          await api(`/api/bronlar/${id}`, { method: "PATCH", body: JSON.stringify({ holat: "Bekor qilingan" }) });
          toast(`Bron #${id} bekor qilindi.`, "success");
          await refreshAll();
        } else if (act === "del") {
          if (!confirm(`Bron #${id} butunlay o'chirilsinmi?`)) return;
          await api(`/api/bronlar/${id}`, { method: "DELETE" });
          toast(`Bron #${id} o'chirildi.`, "success");
          await refreshAll();
        } else if (act === "pay") {
          openPaymentModal(id);
        } else if (act === "move") {
          openMoveModal(id, Number(btn.dataset.xona));
        }
      } catch (err) {
        toast(err.message, "error");
      }
    });
  });
}

function openBookingModal(preselectRoomId = null) {
  const mSel = document.getElementById("bMehmon");
  mSel.innerHTML = state.guests
    .map((g) => `<option value="${g.id}">${escapeHtml(g.ism)} ${escapeHtml(g.familiya)} (${escapeHtml(g.passport)})</option>`)
    .join("");
  const xSel = document.getElementById("bXona");
  xSel.innerHTML = state.rooms
    .map((r) => `<option value="${r.xona_id}">${escapeHtml(r.xona_raqami)} — ${escapeHtml(r.xona_turi)} (${r.holat}) · ${fmtMoney(r.kunlik_narx)}</option>`)
    .join("");
  if (preselectRoomId) xSel.value = String(preselectRoomId);

  document.getElementById("bKirish").value = document.getElementById("searchIn").value || todayStr(0);
  document.getElementById("bChiqish").value = document.getElementById("searchOut").value || todayStr(3);
  document.getElementById("bOldindan").value = "0";
  updatePricePreview();
  openModal("bookingModal");
}

async function updatePricePreview() {
  const xonaId = document.getElementById("bXona").value;
  const kirish = document.getElementById("bKirish").value;
  const chiqish = document.getElementById("bChiqish").value;
  const box = document.getElementById("pricePreview");
  if (!xonaId || !kirish || !chiqish) return;
  try {
    const data = await api(`/api/hisobla-narx?xona_id=${xonaId}&kirish=${kirish}&chiqish=${chiqish}`);
    box.textContent = `Jami narx (${data.kunlar} kun): ${fmtMoney(data.jami_summa)}`;
  } catch (err) {
    box.textContent = err.message;
  }
}

function openMoveModal(bronId, currentRoomId) {
  document.getElementById("mBronId").value = String(bronId);
  const sel = document.getElementById("mXona");
  sel.innerHTML = state.rooms
    .filter((r) => r.xona_id !== currentRoomId)
    .map((r) => `<option value="${r.xona_id}">${escapeHtml(r.xona_raqami)} — ${escapeHtml(r.xona_turi)} (${r.holat})</option>`)
    .join("");
  openModal("moveModal");
}

// ---------------------------------------------------------------------
// Guests
// ---------------------------------------------------------------------
async function loadGuests() {
  const q = document.getElementById("guestSearch").value.trim();
  const params = q ? `?q=${encodeURIComponent(q)}` : "";
  state.guests = await api(`/api/mehmonlar${params}`);
  renderGuests();
}

function renderGuests() {
  const body = document.getElementById("guestsBody");
  if (!state.guests.length) {
    body.innerHTML = `<tr><td colspan="7" class="empty-msg">Mehmonlar topilmadi.</td></tr>`;
    return;
  }
  body.innerHTML = state.guests
    .map(
      (g) => `
      <tr>
        <td>#${g.id}</td>
        <td><strong>${escapeHtml(g.ism)} ${escapeHtml(g.familiya)}</strong></td>
        <td>${escapeHtml(g.passport)}</td>
        <td>${escapeHtml(g.telefon)}</td>
        <td>${escapeHtml(g.email || "—")}</td>
        <td>${g.faol_bronlar}</td>
        <td><button class="btn btn-sm btn-danger" data-del-guest="${g.id}">O'chirish</button></td>
      </tr>`
    )
    .join("");
  body.querySelectorAll("button[data-del-guest]").forEach((btn) => {
    btn.addEventListener("click", async () => {
      const id = Number(btn.dataset.delGuest);
      if (!confirm("Mehmon o'chirilsinmi?")) return;
      try {
        await api(`/api/mehmonlar/${id}`, { method: "DELETE" });
        toast("Mehmon o'chirildi.", "success");
        await refreshAll();
      } catch (err) {
        toast(err.message, "error");
      }
    });
  });
}

// ---------------------------------------------------------------------
// Payments
// ---------------------------------------------------------------------
async function loadPayments() {
  const rows = await api("/api/tolovlar");
  const body = document.getElementById("paymentsBody");
  if (!rows.length) {
    body.innerHTML = `<tr><td colspan="7" class="empty-msg">To'lovlar topilmadi.</td></tr>`;
    return;
  }
  body.innerHTML = rows
    .map(
      (p) => `
      <tr>
        <td>#${p.id}</td>
        <td>#${p.bron_id}</td>
        <td>${escapeHtml(p.mehmon)}</td>
        <td>${escapeHtml(p.xona)}</td>
        <td><strong>${fmtMoney(p.summa)}</strong></td>
        <td>${escapeHtml(p.usul)}</td>
        <td>${String(p.sana).slice(0, 16).replace("T", " ")}</td>
      </tr>`
    )
    .join("");
}

function openPaymentModal(preselectBronId = null) {
  const sel = document.getElementById("pBron");
  const payable = state.bookings.filter((b) => b.holat !== "Bekor qilingan");
  sel.innerHTML = payable
    .map(
      (b) => `<option value="${b.bron_id}">#${b.bron_id} · ${escapeHtml(b.mehmon)} (${escapeHtml(b.xona)}) — qarz: ${fmtMoney(b.qarz)}</option>`
    )
    .join("");
  if (preselectBronId) sel.value = String(preselectBronId);
  const chosen = payable.find((b) => String(b.bron_id) === sel.value);
  document.getElementById("pSumma").value = chosen && Number(chosen.qarz) > 0 ? chosen.qarz : "";
  openModal("paymentModal");
}

// ---------------------------------------------------------------------
// Reports & KPI
// ---------------------------------------------------------------------
async function loadReports() {
  const data = await api("/api/hisobotlar/umumiy");
  const k = data.kpi;
  document.getElementById("kpiTotal").textContent = k.jami_xona;
  document.getElementById("kpiFree").textContent = k.bosh_xona;
  document.getElementById("kpiBusy").textContent = k.band_xona;
  document.getElementById("kpiRepair").textContent = k.tamirda_xona;
  document.getElementById("kpiRevenue").textContent = fmtMoney(k.jami_daromad);
  document.getElementById("kpiDebt").textContent = fmtMoney(k.jami_qarz);

  const maxType = Math.max(...data.tur_boyicha.map((x) => Number(x.amalda_tolangan)), 1);
  document.getElementById("reportByType").innerHTML = data.tur_boyicha
    .map(
      (x) => `
      <div class="bar-row">
        <div class="bar-meta">
          <span><strong>${escapeHtml(x.xona_turi)}</strong> (${x.bronlar_soni} bron)</span>
          <span>${fmtMoney(x.amalda_tolangan)}</span>
        </div>
        <div class="bar-track">
          <div class="bar-fill" style="width:${(Number(x.amalda_tolangan) / maxType) * 100}%"></div>
        </div>
      </div>`
    )
    .join("") || `<p class="empty-msg">Ma'lumot yo'q.</p>`;

  document.getElementById("reportByFloor").innerHTML = data.qavat_boyicha
    .map(
      (x) => `
      <div class="bar-row">
        <div class="bar-meta">
          <span><strong>${x.qavat}-qavat</strong> (${x.band}/${x.jami_xona} band · ${x.bosh} bo'sh)</span>
          <span>${x.bandlik_foizi}%</span>
        </div>
        <div class="bar-track">
          <div class="bar-fill green" style="width:${Number(x.bandlik_foizi)}%"></div>
        </div>
      </div>`
    )
    .join("");

  document.getElementById("reportByMethod").innerHTML = data.usul_boyicha
    .map(
      (x) => `
      <div class="bar-row">
        <div class="bar-meta">
          <span><strong>${escapeHtml(x.usul)}</strong> (${x.tolovlar_soni} ta)</span>
          <span>${fmtMoney(x.jami_summa)} (${x.ulush_foiz}%)</span>
        </div>
        <div class="bar-track">
          <div class="bar-fill" style="width:${Number(x.ulush_foiz)}%"></div>
        </div>
      </div>`
    )
    .join("") || `<p class="empty-msg">To'lovlar yo'q.</p>`;

  document.getElementById("reportTopGuests").innerHTML = data.top_mehmonlar.length
    ? `<table>
        <thead><tr><th>Mehmon</th><th>Bron</th><th>Sarflagan</th></tr></thead>
        <tbody>
          ${data.top_mehmonlar
            .map(
              (m) => `<tr><td><strong>${escapeHtml(m.mehmon)}</strong><br><small style="color:var(--muted)">${escapeHtml(m.telefon)}</small></td><td>${m.bronlar_soni}</td><td>${fmtMoney(m.jami_sarflagan)}</td></tr>`
            )
            .join("")}
        </tbody>
      </table>`
    : `<p class="empty-msg">Ma'lumot yetarli emas.</p>`;
}

// ---------------------------------------------------------------------
// Event wiring
// ---------------------------------------------------------------------
document.querySelectorAll(".tab").forEach((tab) => {
  tab.addEventListener("click", () => {
    document.querySelectorAll(".tab").forEach((t) => t.classList.remove("active"));
    document.querySelectorAll(".tab-panel").forEach((p) => p.classList.remove("active"));
    tab.classList.add("active");
    document.getElementById(`panel-${tab.dataset.tab}`).classList.add("active");
  });
});

document.querySelectorAll("[data-close]").forEach((btn) => {
  btn.addEventListener("click", () => closeModal(btn.dataset.close));
});
document.querySelectorAll(".modal-backdrop").forEach((bd) => {
  bd.addEventListener("click", (e) => {
    if (e.target === bd) bd.classList.add("hidden");
  });
});

["filterFloor", "filterStatus", "filterType"].forEach((id) => {
  document.getElementById(id).addEventListener("change", renderRoomMap);
});

document.getElementById("btnSearchFree").addEventListener("click", async () => {
  const kirish = document.getElementById("searchIn").value;
  const chiqish = document.getElementById("searchOut").value;
  if (!kirish || !chiqish) {
    toast("Kirish va chiqish sanalarini tanlang.", "error");
    return;
  }
  try {
    const free = await api(`/api/xonalar/bosh?kirish=${kirish}&chiqish=${chiqish}`);
    state.freeFilterIds = new Set(free.map((x) => x.xona_id));
    state.freeFilterSums = Object.fromEntries(free.map((x) => [x.xona_id, x.taxminiy_summa]));
    const badge = document.getElementById("freeSearchBadge");
    badge.textContent = `${kirish} → ${chiqish}: ${free.length} ta bo'sh xona`;
    badge.classList.remove("hidden");
    renderRoomMap();
  } catch (err) {
    toast(err.message, "error");
  }
});

document.getElementById("btnClearFree").addEventListener("click", () => {
  state.freeFilterIds = null;
  state.freeFilterSums = {};
  document.getElementById("searchIn").value = "";
  document.getElementById("searchOut").value = "";
  document.getElementById("filterFloor").value = "";
  document.getElementById("filterStatus").value = "";
  document.getElementById("filterType").value = "";
  document.getElementById("freeSearchBadge").classList.add("hidden");
  renderRoomMap();
});

document.getElementById("btnNewBooking").addEventListener("click", () => openBookingModal());
document.getElementById("btnNewBookingTab").addEventListener("click", () => openBookingModal());
document.getElementById("btnNewGuest").addEventListener("click", () => openModal("guestModal"));
document.getElementById("btnNewPayment").addEventListener("click", () => openPaymentModal());

["bXona", "bKirish", "bChiqish"].forEach((id) => {
  document.getElementById(id).addEventListener("change", updatePricePreview);
});

document.getElementById("pBron").addEventListener("change", (e) => {
  const chosen = state.bookings.find((b) => String(b.bron_id) === e.target.value);
  document.getElementById("pSumma").value = chosen && Number(chosen.qarz) > 0 ? chosen.qarz : "";
});

document.getElementById("bookingStatusFilter").addEventListener("change", loadBookings);
document.getElementById("bookingSearch").addEventListener("input", () => {
  clearTimeout(window._bT);
  window._bT = setTimeout(loadBookings, 250);
});
document.getElementById("guestSearch").addEventListener("input", () => {
  clearTimeout(window._gT);
  window._gT = setTimeout(loadGuests, 250);
});

document.getElementById("bookingForm").addEventListener("submit", async (e) => {
  e.preventDefault();
  const f = new FormData(e.target);
  try {
    const bron = await api("/api/bronlar", {
      method: "POST",
      body: JSON.stringify({
        mehmon_id: Number(f.get("mehmon_id")),
        xona_id: Number(f.get("xona_id")),
        kirish_sana: f.get("kirish_sana"),
        chiqish_sana: f.get("chiqish_sana"),
        oldindan_tolov: Number(f.get("oldindan_tolov") || 0),
        usul: f.get("usul"),
      }),
    });
    toast(`Bron #${bron.bron_id} yaratildi (jami: ${fmtMoney(bron.jami_summa)}).`, "success");
    closeModal("bookingModal");
    await refreshAll();
  } catch (err) {
    toast(err.message, "error");
  }
});

document.getElementById("guestForm").addEventListener("submit", async (e) => {
  e.preventDefault();
  const f = new FormData(e.target);
  try {
    const g = await api("/api/mehmonlar", {
      method: "POST",
      body: JSON.stringify({
        ism: f.get("ism"),
        familiya: f.get("familiya"),
        passport: f.get("passport"),
        telefon: f.get("telefon"),
        email: f.get("email") || null,
      }),
    });
    toast(`${g.ism} ${g.familiya} qo'shildi.`, "success");
    e.target.reset();
    closeModal("guestModal");
    await refreshAll();
  } catch (err) {
    toast(err.message, "error");
  }
});

document.getElementById("paymentForm").addEventListener("submit", async (e) => {
  e.preventDefault();
  const f = new FormData(e.target);
  try {
    const p = await api("/api/tolovlar", {
      method: "POST",
      body: JSON.stringify({
        bron_id: Number(f.get("bron_id")),
        summa: Number(f.get("summa")),
        usul: f.get("usul"),
      }),
    });
    toast(`To'lov #${p.id} saqlandi (${fmtMoney(p.summa)}).`, "success");
    closeModal("paymentModal");
    await refreshAll();
  } catch (err) {
    toast(err.message, "error");
  }
});

document.getElementById("moveForm").addEventListener("submit", async (e) => {
  e.preventDefault();
  const bronId = Number(document.getElementById("mBronId").value);
  const newXonaId = Number(document.getElementById("mXona").value);
  try {
    await api(`/api/bronlar/${bronId}`, {
      method: "PATCH",
      body: JSON.stringify({ xona_id: newXonaId }),
    });
    toast(`Bron #${bronId} yangi xonaga ko'chirildi.`, "success");
    closeModal("moveModal");
    await refreshAll();
  } catch (err) {
    toast(err.message, "error");
  }
});

// Boot
(async function init() {
  await checkHealth();
  try {
    await refreshAll();
  } catch (err) {
    toast(err.message, "error");
  }
})();
