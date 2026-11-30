<template>
  <!-- Special trips (plan 014): a sightseeing tour with a guide, the school run, charter orders -->
  <section class="specials">
    <div class="sp-head">
      <div>
        <h2>{{ t("sp.title") }}</h2>
        <div v-if="p.start" class="muted">{{ t("sp.from", { name: p.start.name }) }}<span v-if="p.start.dist"> · {{ dist(p.start.dist) }}</span></div>
      </div>
      <div class="head-tools">
        <label class="given" :title="t('sp.givenHint')">
          <input type="checkbox" :checked="p.given" @change="e => call('uiSpecialSet', 'given', e.target.checked)" />
          <span>{{ t("sp.given") }}</span>
        </label>
        <button class="btn ghost" @click="call('uiSpecialsBack')">{{ t("sp.back") }}</button>
      </div>
    </div>
    <p class="muted small">{{ p.own && p.own.known ? t("sp.ownBus", { name: p.own.name, cls: t("duty.class." + p.own.class), n: p.own.capacity }) : t("sp.ownUnknown") }}</p>

    <div v-if="p.active" class="active" role="status">
      <b>{{ t("sp.active", { title: p.active.title }) }}</b>
      <span v-if="p.active.state === 'run'" class="muted">{{ t("sp.activeRun") }}</span>
      <button v-if="p.active.state === 'run'" class="btn ghost slim" @click="call('uiSpecialCancel')">{{ t("sp.cancel") }}</button>
    </div>
    <div v-if="p.err" class="notice bad"><p>{{ errText(p.err) }}</p></div>
    <div v-if="p.busy === 'start' || p.busy === 'pois'" class="loading small"><span class="spin"></span><b>{{ t(p.busy === "start" ? "sp.finding" : "sp.loading") }}</b></div>
    <div v-if="p.busy === 'route'" class="loading small"><span class="spin"></span><b>{{ t("sp.route") }}</b></div>

    <div v-if="p.tour" class="cols">
      <!-- the tour -->
      <article class="card-sp">
        <h3>🏰 {{ t("sp.tour.title") }}</h3>
        <div class="seg" role="group" :aria-label="t('sp.tour.title')">
          <button v-for="m in p.tour.lengths" :key="m" :class="{ on: p.tour.minutes === m }" @click="call('uiSpecialSet', 'minutes', m)">{{ t("sp.tour.len", { n: m / 60 }) }}</button>
        </div>
        <template v-if="p.tour.sights">
          <p class="muted small">{{ t("sp.tour.hint", { n: p.tour.sights.length }) }}</p>
          <ol class="sights">
            <li v-for="(x, i) in p.tour.sights" :key="i">
              <span class="nm">{{ x.name }}</span>
              <small>{{ t("sp.kind." + x.kind) }} · {{ dist(x.dist) }}<span v-if="x.visit" class="tag">{{ t("sp.tour.visit", { n: x.visit }) }}</span><span v-if="x.credit === 'wikipedia'" class="tag wiki">W</span></small>
            </li>
          </ol>
          <p class="sum">{{ t("sp.tour.sum", { km: p.tour.km, min: p.tour.estimate, n: p.tour.group, pay: p.tour.pay }) }}</p>
          <p v-if="p.tour.bus && p.tour.bus.known && p.given" class="muted small">{{ t("sp.bus", { name: p.tour.bus.name, cls: t("duty.class." + p.tour.bus.class) }) }}</p>
          <button class="btn go" :disabled="busy" @click="call('uiTourStart')">{{ t("sp.tour.go") }}</button>
        </template>
        <p v-else class="muted">{{ t("sp.tour.none") }}</p>
      </article>

      <!-- the school run -->
      <article class="card-sp">
        <h3>🎒 {{ t("sp.school.title") }}</h3>
        <template v-if="p.school.weekend"><p class="muted">{{ t("sp.school.weekend") }}</p></template>
        <template v-else>
          <div class="seg" role="group" :aria-label="t('sp.school.title')">
            <button v-for="dir in ['morning', 'afternoon']" :key="dir" :class="{ on: p.school.dir === dir }" @click="call('uiSpecialSet', 'dir', dir)">{{ t("sp.school." + dir) }}</button>
          </div>
          <p class="muted small">{{ p.school.dir === "afternoon" ? t("sp.school.homeHint") : t("sp.school.hint", { bell: p.school.bell }) }}</p>
          <p v-if="!p.school.window" class="warn small">{{ t("sp.school.outside") }}</p>
          <div v-if="p.school.busy" class="loading small"><span class="spin"></span><b>{{ t("sp.school.busy") }}</b></div>
          <template v-else-if="p.school.stops">
            <ol class="sights">
              <li v-for="(x, i) in p.school.stops" :key="i" :class="{ school: x.school }">
                <span class="nm">{{ x.name }}</span>
                <small>{{ x.school ? t("sp.school.school") : t("sp.school.kids", { n: x.kids }) }}<template v-if="x.village && x.village !== x.name"> · {{ x.village }}</template></small>
              </li>
            </ol>
            <p class="sum">{{ t("sp.school.total", { n: p.school.total }) }}</p>
            <p v-if="!p.school.fits" class="warn small">{{ t("sp.err.small") }}</p>
            <button class="btn go" :disabled="busy || !p.school.fits" @click="call('uiSchoolStart')">{{ t("sp.school.go") }}</button>
          </template>
          <p v-else-if="p.school.err" class="muted">{{ errText(p.school.err) }}</p>
        </template>
      </article>

      <!-- charter orders -->
      <article class="card-sp">
        <h3>🚌 {{ t("sp.orders.title") }}</h3>
        <p class="muted small">{{ t("sp.orders.hint") }}</p>
        <div v-for="o in p.orders" :key="o.id" class="order">
          <div class="o-top"><b>{{ t("sp.order." + o.kind) }}</b><span class="pay">{{ t("sp.order.pay", { n: o.pay }) }}</span></div>
          <div class="o-way">{{ o.from }} → {{ o.to }}</div>
          <small class="muted">{{ t("sp.order.line", { n: o.group, time: o.pickup, km: o.km }) }} · {{ t("sp.order.due", { time: o.due }) }}<template v-if="o.dist != null"> · {{ t("sp.order.away", { d: dist(o.dist) }) }}</template></small>
          <div class="o-act">
            <span v-if="!o.fits" class="warn small">{{ t("sp.order.small") }}</span>
            <button class="btn slim go" :disabled="busy || !o.fits" @click="call('uiCharterAccept', o.i)">{{ t("sp.order.take") }}</button>
          </div>
        </div>
        <p v-if="!p.orders.length" class="muted">{{ t("sp.orders.none") }}</p>
      </article>
    </div>
    <p class="muted small credit">{{ t("sp.credit") }}</p>
  </section>
</template>

<script setup>
import { computed } from "vue"
import { call, distance } from "./store.js"
import { t } from "./i18n.js"

const props = defineProps({ s: { type: Object, required: true } })
const p = computed(() => props.s.specials || {})
const dist = m => distance(m, props.s.units, t)
const busy = computed(() => !!(p.value.busy || p.value.active || props.s.tripActive || props.s.starting))

function errText(e) {
  const key = "sp.err." + e
  const text = t(key)
  return text === key ? t("sp.err.failed") : text
}
</script>

<style scoped lang="scss">
.specials { display: flex; flex-direction: column; gap: 10px; min-height: 0; height: 100%; }
.sp-head { display: flex; justify-content: space-between; align-items: flex-start; gap: 12px; h2 { margin: 0 0 2px; } }
.head-tools { display: flex; align-items: center; gap: 12px; }
.given { display: flex; align-items: center; gap: 6px; font-weight: 700; cursor: pointer; input { width: 18px; height: 18px; } }
.cols { flex: 1; min-height: 0; display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 12px; align-items: start;
  > * { max-height: 100%; overflow-y: auto; } }
.card-sp { display: flex; flex-direction: column; gap: 8px; padding: 12px; border-radius: 10px; background: var(--panel-3);
  h3 { margin: 0; } .btn.go { align-self: flex-start; } }
.seg { display: flex; flex-wrap: wrap; gap: 6px;
  button { padding: 6px 12px; border: 0; border-radius: 8px; background: var(--panel); color: var(--ink); font: inherit; font-weight: 700; cursor: pointer;
    &.on { background: var(--line); color: var(--ink-on-line); } &:focus-visible { outline: 2px solid var(--ink); } } }
.sights { margin: 0; padding-left: 22px; display: flex; flex-direction: column; gap: 4px;
  li { line-height: 1.25; } .nm { font-weight: 700; display: block; } small { color: var(--muted); font-size: 12px; }
  li.school .nm { color: var(--line); } }
.tag { display: inline-block; margin-left: 6px; padding: 0 6px; border-radius: 99px; background: var(--panel); font-size: 11px; font-weight: 700;
  &.wiki { font-family: serif; } }
.sum { margin: 0; font-weight: 700; }
.order { display: flex; flex-direction: column; gap: 3px; padding: 8px 10px; border-radius: 8px; background: var(--panel);
  .o-top { display: flex; justify-content: space-between; gap: 8px; } .pay { color: var(--ok, #6c6); font-weight: 800; }
  .o-way { font-weight: 600; } .o-act { display: flex; justify-content: flex-end; align-items: center; gap: 8px; } }
.active { display: flex; align-items: center; gap: 10px; padding: 8px 12px; border-radius: 8px; background: var(--panel-3); }
.warn { color: var(--late); }
.small { font-size: 13px; }
p { margin: 0; line-height: 1.35; }
.credit { margin-top: auto; }
.loading { display: flex; align-items: center; gap: 10px; }
</style>
