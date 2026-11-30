# План: екскурсії з гідом, шкільні рейси, замовлення (чартери)

Дата: 2026-11-30 · Статус: зроблено 2026-11-30 у гілці `plan014` (локально, у грі не перевірено) · Репо: `D:\Projects\earth-bus-routes` ·
Служба даних 0.13.2 → 0.14.0

## Що попросив гравець
Три нові види роботи для автобуса:
1. **Оглядова екскурсія** на туристичному автобусі (Tourliner, Evadys, будь-який туристичний / міжміський): коло на 1 або 2 години від
   найближчого вокзалу повз 3–8 пам'яток і назад. Перед кожною пам'яткою (~300 м) інформатор голосом країни каже коротко, що це, з
   OSM-тегів і першого речення Вікіпедії; на HUD — назва, текст і «Wikipedia, CC BY-SA». Біля 1–2 найкращих група виходить на кілька хвилин.
2. **Шкільний рейс** уранці буднього дня (06:30–07:45): школа поруч, 2–5 сіл навколо, діти на зупинках (сталі числа), від найдальшого
   села до школи, бути до дзвоника (07:55), пізно — штраф. Додому — 14:00–15:00.
3. **Замовлення (чартер)**: 2–4 замовлення на день біля гравця (весілля від церкви до ресторану, фанати від стадіону до вокзалу,
   корпоративна поїздка до пам'ятки, трансфер), плата за відстань і групу, термін; автобус має вмістити групу (свій або виданий, як у наряді);
   порожнім до місця посадки (GPS), група сідає, до місця призначення, плата (пізно чи різко — менше).

## Що знайшов (джерела, ліцензії)
- **Пам'ятки, школи, місця** — OpenStreetMap через службу даних (Overpass): `tourism=attraction|museum|viewpoint|gallery|zoo|theme_park`,
  `historic=castle|fort|manor|palace|monastery|ruins|city_gate|tower|archaeological_site|church|citywalls`, `historic=monument|memorial`
  лише з `wikidata` (інакше тисячі табличок і Stolpersteine), `amenity=place_of_worship` з `wikidata`, `natural=peak`; школи
  `amenity=school`; місця для замовлень: церкви, `events_venue|community_centre|restaurant`, `leisure=stadium`, `railway=station|halt`
  (без метро), `tourism=hotel`. ODbL — атрибуція вже є, на сторінці додано рядок.
- **Важливість** пам'ятки: вид (замок 6, палац 5, руїни/монастир 4, музей/оглядова 3, храм/пам'ятник/вершина 2) + `wikidata` 3 +
  `wikipedia` 2 + `heritage` 2 + `description` 1 + `tourism=attraction` 1 + вершина від 1000 м 1.
- **Вікіпедія**: REST `https://<мова>.wikipedia.org/api/rest_v1/page/summary/<назва>` (поле `extract`), а коли тег `wikipedia` іншою
  мовою — назва статті з Wikidata (`wbgetentities&props=sitelinks&sitefilter=<мова>wiki`). Чесний User-Agent служби (з адресою репо, як
  просить політика Wikimedia). Текст — **CC BY-SA 4.0**: на HUD під кожним текстом «Text: Wikipedia, CC BY-SA 4.0», на сторінці й у
  підсумку теж; голосом джерело не промовляється (щоразу повторювати — заважає), але воно на екрані в ту саму мить.
- **Що вже знає BeamNG.Earth.** `beamngEarth_api.places(lat, lon, opts, cb)` (API 1.4/1.8) — місця Overture з категоріями, у радіусі 3 км
  (або 25 км лише з уже завантажених клітинок, `cachedOnly`). Не взяв: немає `wikidata`/`heritage` для ранжування й описів, назви
  категорій Overture не перевірені (у коді Earth їх перелік не знайшов), і це йде через компаньйон Earth. Локальні POI Earth (задача 044:
  хрести, вказівники, пам'ятні знаки з Layercake) — лише моделі у світі, API для аддонів їх не віддає. `places.lua` — закладки гравця.
  Тож джерело — OSM через нашу службу; Earth `places` лишається запасним варіантом на майбутнє.
- **Overpass** 2026-11-30 у моєму живому тесті: див. «Не перевірено».

## Як зроблено

### Служба даних 0.14.0: `GET /v1/pois?lat=..&lon=..[&lang=..|&cc=..&ui=..]`
- Один запит Overpass на клітинку ~5 км (`pois1_<lat>_<lon>`, тиждень на диску, як інші відповіді), кілька `out` з власною межею
  (пам'ятки 1500 → найкращі 120, школи 300 → 60 найближчих, місця по 40 кожного виду). Бюджет 90 с і `Abandoned`, як усюди.
- Кожна пам'ятка отримує `say` — що каже гід **мовою країни** (та сама мова, що в інформатора: `announce_lang` з країни за GeoNames):
  «Před námi Zámek Náchod.» + перші 1–2 речення статті (без дужок, до 220 знаків), а без статті — рік (`start_date`), висота вершини,
  `description`, «чи пам'ятка під охороною». Слова для 13 мов (uk, cs, sk, pl, de, hu, ro, fr, it, es, pt, nl, en); інші мови — назва й
  текст статті. `credit`: `wikipedia` | `osm`.
- Вікіпедія: лише 12 найкращих пам'яток біля точки, разом ≤ 20 с, лише поки гра чекає на відповідь; стаття (і її відсутність) тримається
  місяць; Вікіпедія недоступна — 2 хв не питаємо, пам'ятки йдуть з текстами OSM.
- Тести: `tests/test_pois.py` (12).

### Мод
- **Чисті модулі** (тести `tests/test_specials.lua`, 19): `specials.lua` (фіксована група замість моделі пасажирів, розклад одного рейсу,
  який автобус узяти, плата), `tour.lua` (вибір пам'яток у межах 9 / 18 км, ≥ 1,2 км одна від одної, коло: найближча + 2-opt, оцінка часу,
  1 / 2 зупинки-огляди 20 / 25+15 хв, коли говорить гід), `school.lua` (школа дня з 4 найближчих, села 2–14 км по один бік від школи,
  найдальше першим, зупинка села — найближча з `/v1/mapstops` у 800 м, діти за розміром села, до дзвоника), `charter.lua` (замовлення дня:
  4 види, по 2 на вид, сталі для дня й місця, 2–4 на показ, пізно ввечері — трансфер через годину).
- **trip.lua — лише прапорець** `plan.group`: хто сідає на зупинці (`board[i]`), куди виходить (`destOf(i, k)`), огляд (`visit[i]`: усі
  виходять, годинник іде вперед на огляд, потім сідають), термін (`due[i]` → примітка «Late for school», −25 % сервісу). Група — без
  квитків, подій диспетчера й пересадок. `scoring.lua` приймає власні ваги: екскурсія — комфорт 350, школа — пунктуальність 400 і безпека 300,
  чартер — пунктуальність і комфорт по 300.
- **Гра** (`specialrun.lua`, приєднаний до main як `dutyrun`): сторінка «★ Спецрейси» (кнопка біля «Наряд»), маршрут через будівник
  (`makeRoute`, режим express: зупинки — лише точки), старт як у наряду (поруч — одразу, інакше телепорт до першої зупинки), автобус
  «під завдання» (`replaceBus`, як етап B наряду: клас за групою, туристичний для екскурсії), порожній рейс чартера (GPS, HUD «service»,
  годинник), гід під час рейсу (`voice.sayText`: `/v1/say?text=..&gong=0`), плата в кінці (`res.revenue` = плата за роботу; її бере кар'єра).
  У main — 9 рядків (require, модель, кадр, HUD, finishTrip ×2, телепорт, attach).
- **UI**: `SpecialsPage.vue` (три колонки), `SpecialResult.vue` (плата, мінуси за запізнення / різку їзду, «гід розповів про n з m»), блок
  на HUD (`app.vue`: текст гіда з джерелом, огляд, дзвоник, термін). 81 ключ меню, 10 HUD, 13 тостів × 13 мов.
- Тести гри: `tests/test_specialrun.lua` (6): сторінка, екскурсія від старту до плати (гід говорив, група двічі сідала), шкільний рейс поза
  годинами (годинник на ранок, телепорт до найдальшого села), вихідні, чартер з порожнім рейсом, завелика група й скасування.
- Знімки поза грою: `docs/shots/menu-specials.png`, `menu-specialresult.png`, `hud-tourguide.png`.

### Плата (кредити кар'єри)
- Екскурсія: 20 + 25/год + 0,4/турист; школа: 15 + 1,5/км + 0,3/дитина; чартер: 25 + 2,5/км + 0,6/особа.
- Запізнення понад 2 хв: −4 % за хвилину (до 40 % від плати); різка їзда: до −40 % (за комфортом). Кар'єра далі множить, як завжди.

## Рішення, яких не було в запиті
- Шкільний рейс **поза годинами** (у будень) можна почати: годинник переводиться на ранок (07:05) чи на 14:10, про це тост. У вихідні —
  «немає школи» (за запитом).
- Огляд пам'ятки не змушує гравця чекати 20 хв: коли всі вийшли, годинник іде вперед, розклад це враховує.
- Пам'ятки далі 600 м від дороги екскурсії гід не згадує (їх не видно); пам'ятка, яку проїхали, не дочекавшись тексту, — пропущена.
- Екскурсія дозволена на будь-якому автобусі; «взяти автобус під завдання» дає туристичний.

## НЕ перевірено в грі
- Усе: сторінка в CEF, телепорт і видача автобуса, порожній рейс чартера з GPS, текст гіда голосом (WAV через `/v1/say?text=`),
  перехід годинника під час огляду, `world.vehicleModel` (`getJBeamFilename`, `partConfig`).
- **Overpass живцем**: 2026-11-30 запит `/v1/pois` для Náchod не пройшов у межах 90 с (overpass-api.de 502, два дзеркала — тайм-аут 45 с),
  див. примітку нижче. Вікіпедію живцем не питав (запит не дійшов до неї). Логіка текстів перевірена лише тестами з підставними відповідями.
- Українська та інші переклади — мої, без носія.

## Доповнення 2026-11-30: коли Overpass лежить
- Живий запит: усі дзеркала Overpass віддавали 502 / тайм-аут навіть на крихітний запит (о 16:4x відповів лише private.coffee).
- Тепер `/v1/pois` дає Overpass лише 45 с (`fetch_upstream(budget=)`), після невдачі 5 хв його не питає, а бере:
  - **пам'ятки** — статті Вікіпедії мови країни в радіусі 10 км (MediaWiki `list=geosearch`, до 500) + один SPARQL Wikidata по цих
    статтях (`VALUES ?article`, класи замок / замок-шато / садиба / руїни / монастир / музей / храм / каплиця / собор / пам'ятник /
    оглядова вежа / гора / вершина / пам'ятка / вежа / зоопарк). Запит `wikibase:around` (порада координатора) займав 15–30 с і більше,
    у Празі 8 км — тайм-аут, тому від нього відмовився. Назва — заголовок статті без «(…)»; палац (Q16560) і фортифікація (Q57821) —
    «пам'ятка», а не «zámek»/«hrad»; шато, яке водночас замок, — замок, коли назва це каже (Pražský hrad).
  - **школи й місця** — Photon reverse (`osm_tag`, 6 запитів, не більше 3 разом із Вікіпедією), з його 60-секундною паузою після збою.
  - Відповідь обхідним шляхом тримається добу (`pois1fb_<мова>_…`), лише коли всі частини прийшли; поле `source` каже, звідки кожна частина.
  - Пошук Вікіпедії інколи відповідає `cirrussearch-too-busy-error` (HTTP 200): ще дві спроби через 2 с; помилка API ніколи не кешується як «тут нічого».
  - Текст без статті (лише факти Wikidata, CC0) має `credit: wikidata`, HUD тоді джерела не пише.
- Живцем (порт 47643, кеш у scratchpad): Náchod 66 с (45 с чекав Overpass) — 81 пам'ятка, 38 шкіл, місця 39/36/5/40/37, тексти Вікіпедії 12 з 12;
  Praha 20 с — 101 пам'ятка, 50 шкіл, 39/34/28/40/38, 12 з 12; повторний Náchod — 0 с з кешу.

## CHANGELOG

### Added
- **Special trips** (plan 014), a "★ Specials" button next to "Duty":
  - **Sightseeing tour** (1 or 2 hours): a round from the nearest bus station past 3–8 sights of OpenStreetMap (castles, palaces, museums,
    churches and memorials with a Wikidata item, viewpoints, peaks; ranked, spread out) and back; the group gets off at the best one or two
    (the clock moves on by the visit). Before each sight the guide speaks in the language of the country: its kind and year from the map,
    or the first sentences of its Wikipedia article; the HUD shows the text and its source ("Wikipedia, CC BY-SA 4.0"). Comfort weighs more.
  - **School run** on weekday mornings (06:30–07:45; home 14:00–15:00): the school of the day, 2–5 villages on one side of it, children at
    their stops (the same all day), from the farthest village; after the bell at 07:55 a "Late for school" note. Outside those hours the
    clock moves to the run.
  - **Charter orders**: 2–4 a day round you (a wedding, football fans, a company outing, a hotel transfer) with a group, a pick-up time and a
    pay; drive empty to the pick-up (GPS, HUD), carry the group; late or rough means less pay. A group too big for your bus needs "Take a bus
    that fits the job" (the depot gives one, as in a duty).
  - Each job pays career credits; the result page shows the pay and what was taken off it.
- Trips may carry a fixed group (who boards where, who gets off where, a visit, a due time) and weigh the score parts their own way.

### Data service 0.14.0
- `GET /v1/pois`: the sights (with the guide's text in the country's language and its credit), schools and venues round a point; one
  Overpass request per 5 km cell kept a week; Wikipedia summaries (REST API, honest User-Agent) for the best 12 sights within 20 s, kept a month.
  When Overpass does not answer within 45 s: the sights from Wikipedia's geosearch and Wikidata, the schools and venues from Photon, kept a day.
