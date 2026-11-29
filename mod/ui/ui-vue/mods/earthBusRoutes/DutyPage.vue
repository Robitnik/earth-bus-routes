<template>
  <!-- A duty (plan 010): the choices, then the sheet the depot gives (trips of several lines, the buses, a break) -->
  <section class="duty">
    <div class="duty-head">
      <div>
        <h2>{{ t("duty.title") }}</h2>
        <div v-if="d && d.hub" class="muted">{{ t("duty.hub", { name: d.hub.name }) }}<span v-if="d.hub.dist != null"> · {{ dist(d.hub.dist) }}</span></div>
        <div v-else-if="d && d.busy === 'hub'" class="muted">{{ t("duty.findingHub") }}</div>
      </div>
      <button class="btn ghost" @click="call('uiDutyBack')">{{ t("duty.back") }}</button>
    </div>

    <div class="cols">
    <div v-if="d" class="form">
      <div class="field">
        <span class="lab">{{ t("duty.start") }}</span>
        <Pick :value="d.form.startMode === 'at' ? d.form.startSec : 'now'" :options="startOptions" :aria-label="t('duty.start')" @pick="pickStart" />
      </div>
      <div class="field">
        <span class="lab">{{ t("duty.length") }}</span>
        <div class="seg" role="group" :aria-label="t('duty.length')">
          <button v-for="m in d.durations" :key="m" :class="{ on: d.form.minutes === m }" @click="set('minutes', m)">{{ t("duty.hours", { n: m / 60 }) }}</button>
        </div>
      </div>
      <div class="field">
        <span class="lab">{{ t("duty.gearbox") }}</span>
        <div class="seg" role="group" :aria-label="t('duty.gearbox')">
          <button v-for="g in ['any', 'manual', 'auto']" :key="g" :class="{ on: d.form.gearbox === g }" @click="set('gearbox', g)">{{ t("duty.gb." + g) }}</button>
        </div>
      </div>
      <div class="field" :title="t('duty.swapsHint')">
        <span class="lab">{{ t("duty.swaps") }}</span>
        <div class="seg" role="group" :aria-label="t('duty.swaps')">
          <button v-for="n in d.swapChoices" :key="n" :class="{ on: d.form.swaps === n }" @click="set('swaps', n)">{{ n }}</button>
        </div>
      </div>
      <div class="field" :title="t('duty.prHint')">
        <span class="lab">{{ t("duty.priority") }}</span>
        <div class="seg" role="group" :aria-label="t('duty.priority')">
          <button v-for="p in d.priorities" :key="p" :class="{ on: d.form.priority === p }" @click="set('priority', p)">{{ t("duty.pr." + p) }}</button>
        </div>
      </div>
      <p class="muted small">
        {{ t("duty.buses", { n: d.buses.total }) }}<template v-if="classList"> · {{ classList }}</template>
      </p>
      <p v-if="d.buses.all > 0 && d.buses.total === 0" class="warn">{{ t("duty.noBuses") }}</p>
      <p class="muted small">{{ t("duty.stage") }}</p>
      <div class="row">
        <button v-if="!d.sheet" class="btn go" :disabled="!!d.busy || !d.hub" @click="call('uiDutyBuild')">
          {{ d.busy === 'lines' ? t("duty.making") : t("duty.make") }}
        </button>
        <template v-else>
          <button class="btn go" :disabled="!!d.busy || !!(s && (s.tripActive || s.starting))" @click="call('uiDutyStart')">{{ t("duty.go") }}</button>
          <button class="btn ghost" :disabled="!!d.busy" @click="call('uiDutyBuild', true)">{{ d.busy === 'lines' ? t("duty.making") : t("duty.another") }}</button>
        </template>
      </div>
      <div v-if="d.err" class="notice bad"><p>{{ errText }}</p></div>
    </div>

    <div v-if="d && d.sheet" class="sheet" role="table" :aria-label="t('duty.title')">
      <div class="sheet-head"><span class="duty-no">{{ t("duty.no", { no: d.sheet.no }) }}</span> {{ t("duty.sheet", { place: d.sheet.place, from: d.sheet.from, to: d.sheet.to, trips: d.sheet.trips, buses: d.sheet.buses }) }}</div>
      <div v-for="(r, i) in d.sheet.rows" :key="i" class="srow" :class="r.kind" role="row">
        <span class="at">{{ r.at }}</span>
        <template v-if="r.kind === 'trip'">
          <span class="no">{{ r.no }}.</span>
          <span class="plate" :style="{ background: r.colour || 'var(--line)', color: ink(r.colour) }">{{ r.ref }}</span>
          <span class="what">
            <b>{{ r.from }} → {{ r.to }}</b>
            <small>
              {{ r.stops >= r.total ? t("duty.trip.full", { n: r.stops }) : t("duty.trip.part", { n: r.stops, total: r.total }) }}
              <span v-if="r.short" class="tag">{{ t("duty.trip.short") }}</span>
              <span v-if="r.peak" class="tag peak">{{ t("duty.trip.peak") }}</span>
              <span v-if="r.known" class="tag">{{ t("duty.trip.known") }}</span>
              · {{ t("duty.trip.arrive", { time: r.arrive }) }}
            </small>
          </span>
          <span class="busno">№ {{ r.bus }}</span>
        </template>
        <span v-else-if="r.kind === 'report'" class="what">
          <b>{{ t("duty.row.report", { no: r.bus.no, name: r.bus.name }) }}</b>
          <small>{{ busInfo(r.bus) }}</small>
        </span>
        <span v-else-if="r.kind === 'swap'" class="what">
          <b>{{ t("duty.row.swap", { old: r.old, no: r.bus.no, name: r.bus.name }) }}</b>
          <small>{{ busInfo(r.bus) }}</small>
        </span>
        <span v-else-if="r.kind === 'break'" class="what"><b>{{ t("duty.row.break", { n: r.minutes }) }}</b></span>
        <span v-else-if="r.kind === 'run'" class="what"><b>{{ t("duty.row.run", { place: r.place }) }}</b></span>
        <span v-else-if="r.kind === 'end'" class="what"><b>{{ t("duty.row.end") }}</b></span>
      </div>
    </div>
    </div>
  </section>
</template>

<script setup>
import { computed } from "vue"
import Pick from "./Pick.vue"
import { call, distance, plateInk, pad } from "./store.js"
import { t } from "./i18n.js"

const props = defineProps({ s: { type: Object, required: true } })
const d = computed(() => props.s.duty)
const ink = c => plateInk(c)
const dist = m => distance(m, props.s.units, t)
const set = (k, v) => call("uiDutySet", k, v)

// "now", then every quarter of an hour from 04:00 to 23:00
const startOptions = computed(() => {
  const out = [{ value: "now", label: t("duty.now") }]
  for (let q = 16; q <= 92; q++) {
    const sec = q * 900
    out.push({ value: sec, label: pad(Math.floor(sec / 3600)) + ":" + pad((sec % 3600) / 60) })
  }
  return out
})
function pickStart(v) {
  if (v === "now") set("startMode", "now")
  else set("startSec", v)
}

const CLASSES = ["mini", "midi", "city", "artic", "regional", "coach"]
const classList = computed(() => {
  const c = d.value && d.value.buses && d.value.buses.counts
  if (!c) return ""
  return CLASSES.filter(k => c[k]).map(k => t("duty.class." + k) + " " + c[k]).join(", ")
})

function busInfo(b) {
  const parts = [t("duty.class." + b.class)]
  if (b.gearbox) parts.push(t("duty.gb." + b.gearbox))
  if (b.own) parts.push(t("duty.own"))
  if (b.livery) parts.push(t("duty.livery", { op: b.livery }))
  if (b.gearboxMissed) parts.push(t("duty.gbMissed"))
  return parts.join(" · ")
}

const errText = computed(() => {
  const e = d.value && d.value.err
  if (!e) return ""
  const key = "duty.err." + e
  const text = t(key)
  return text === key ? t("duty.err.failed") : text
})
</script>

<style scoped lang="scss">
.duty { display: flex; flex-direction: column; gap: 12px; min-height: 0; height: 100%; }
.cols { flex: 1; min-height: 0; display: grid; grid-template-columns: minmax(380px, 470px) 1fr; gap: 12px; align-items: start;
  > * { max-height: 100%; overflow-y: auto; } }
.duty-head { display: flex; justify-content: space-between; align-items: flex-start; gap: 12px; h2 { margin: 0 0 2px; } }
.form { display: flex; flex-direction: column; gap: 10px; padding: 12px; border-radius: 10px; background: var(--panel-3); }
.field { display: grid; grid-template-columns: 110px 1fr; align-items: center; gap: 10px; }
.lab { font-weight: 700; color: var(--muted); }
.seg { display: flex; flex-wrap: wrap; gap: 6px;
  button { padding: 7px 12px; border: 0; border-radius: 8px; background: var(--panel); color: var(--ink); font: inherit; font-weight: 700; cursor: pointer;
    &.on { background: var(--line); color: var(--ink-on-line); } &:focus-visible { outline: 2px solid var(--ink); } } }
.row { display: flex; gap: 8px; flex-wrap: wrap; }
.small { font-size: 13px; }
p { margin: 0; line-height: 1.35; }
.warn { color: var(--late); font-size: 13px; }
.sheet { display: flex; flex-direction: column; border-radius: 10px; background: var(--panel-3); overflow: hidden; }
.sheet-head { padding: 10px 12px; font-weight: 700; box-shadow: inset 0 -1px 0 var(--hair); }
.duty-no { padding: 1px 8px; margin-right: 6px; border-radius: 5px; background: var(--line); color: var(--ink-on-line); }
.srow { display: flex; align-items: center; gap: 10px; padding: 8px 12px; box-shadow: inset 0 -1px 0 var(--hair);
  &.report, &.swap { background: rgba(255, 255, 255, 0.04); }
  &.break, &.run, &.end { color: var(--muted); } }
.at { flex: none; width: 48px; font-variant-numeric: tabular-nums; font-weight: 700; }
.no { flex: none; width: 22px; color: var(--muted); }
.plate { flex: none; min-width: 34px; padding: 2px 6px; border-radius: 5px; text-align: center; font-weight: 800; }
.what { flex: 1; min-width: 0; display: flex; flex-direction: column;
  b { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  small { color: var(--muted); font-size: 12px; } }
.tag { display: inline-block; margin-left: 4px; padding: 0 6px; border-radius: 99px; background: var(--panel); font-size: 11px; font-weight: 700;
  &.peak { color: var(--late); } }
.busno { flex: none; color: var(--muted); font-weight: 700; }
</style>
