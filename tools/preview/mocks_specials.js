// Preview states of the special trips (plan 014): the Specials page, the result of a charter, the HUD with the tour guide.
export function specialsMenuStates(common, stations) {
  const specials = {
    busy: null, err: null, given: false, supported: true, start: { name: "Náchod, aut. nádraží", dist: 240 },
    own: { known: true, name: "City Bus", class: "city", capacity: 95, seats: 30 }, wiki: { lang: "cs", asked: 6, got: 4 },
    tour: { minutes: 60, lengths: [60, 120], km: 21.4, estimate: 64, group: 26, pay: 57, bus: { known: true, name: "City Bus", class: "city" },
      sights: [
        { name: "Zámek Náchod", kind: "palace", visit: 20, credit: "wikipedia", dist: 900 },
        { name: "Dobrošov, Jiráskova chata", kind: "viewpoint", credit: "osm", dist: 4800 },
        { name: "Pevnost Dobrošov", kind: "castle", credit: "wikipedia", dist: 5100 },
        { name: "Kostel sv. Vavřince", kind: "church", credit: "wikipedia", dist: 300 },
      ] },
    school: { window: "morning", weekend: false, dir: "morning", bell: "07:55", school: "ZŠ Plhov", total: 31, fits: true,
      bus: { known: true, name: "City Bus", class: "city" },
      stops: [{ name: "Babí, rozc.", kids: 6, village: "Babí" }, { name: "Studnice, obecní úřad", kids: 9, village: "Studnice" },
        { name: "Kramolna, u kapličky", kids: 7, village: "Kramolna" }, { name: "Vysokov", kids: 9, village: "Vysokov" }, { name: "ZŠ Plhov", kids: 31, school: true }] },
    orders: [
      { i: 1, id: "wedding1", kind: "wedding", group: 44, from: "Kostel sv. Michaela", to: "Hotel U Beránka", pickup: "13:30", due: "14:15", km: 6.2, minutes: 10, pay: 67, fits: true, dist: 1800 },
      { i: 2, id: "fans1", kind: "fans", group: 58, from: "Městský stadion Hronov", to: "Náchod, žel. st.", pickup: "17:45", due: "18:40", km: 9.1, minutes: 14, pay: 82, fits: true, dist: 7400 },
      { i: 3, id: "company2", kind: "company", group: 31, from: "Hotel Sport", to: "Pevnost Dobrošov", pickup: "18:15", due: "19:00", km: 5.5, minutes: 9, pay: 58, fits: true, dist: 2600 },
    ],
  }
  return {
    specials: { ...common, screen: "specials", stations, specials },
    specialsbus: { ...common, screen: "specials", stations, specials: { ...specials, given: true, own: { known: false },
      orders: specials.orders.map((o, k) => ({ ...o, fits: k !== 1 })) } },
    specialresult: { ...common, screen: "result", result: { show: true, points: 812, grade: "A", stars: 4, parts: { punctuality: 0.88, service: 1, comfort: 0.74, safety: 0.95 },
      passengers: 44, revenue: 61, tickets: 0, counts: {}, served: 2, planned: 2, missed: 0, notes: [], ref: "Charter", colour: "#5a6fb5", from: "Kostel sv. Michaela",
      to: "Hotel U Beránka", minutes: 21, scheduled: true, canContinue: true, totals: { trips: 8, passengers: 258 }, career: { earned: 84, unlocked: [] },
      special: { kind: "charter", pay: 61, base: 67, lateMin: 0, latePct: 0, comfortPct: 10, group: 44, from: "Kostel sv. Michaela", to: "Hotel U Beránka" } } },
  }
}

export function specialsHudStates(base) {
  const clone = o => JSON.parse(JSON.stringify(o))
  const route = { ...base.route, ref: "Tour", to: "Okružní jízda", colour: "#b0803a" }
  return {
    tourguide: { ...clone(base), route, onboard: 26, capacity: 50, seats: 50,
      special: { kind: "tour", title: "Tour", group: 26, pay: 57, say: { name: "Zámek Náchod",
        text: "Před námi Zámek Náchod. Zámek Náchod je rozsáhlý zámecký komplex nad městem Náchod. Patří k největším zámkům v Česku.", credit: "wikipedia" } } },
    tourvisit: { ...clone(base), route, special: { kind: "tour", title: "Tour", group: 26, pay: 57, visit: { name: "Zámek Náchod", min: 20 } } },
    schoolrun: { ...clone(base), route: { ...base.route, ref: "Škola", to: "ZŠ Plhov", colour: "#e0b000" }, special: { kind: "school", title: "School", group: 31, bell: "07:55" } },
  }
}
