# План: поломка автобуса з підмінним і контроль квитків

Дата: 2026-11-30 · Статус: зроблено 2026-11-30 у гілці `plan013` (локально, у грі не перевірено) · Репо: `D:\Projects\earth-bus-routes`

## Що сказав гравець
Дві речі: (1) **поломка автобуса**: рідко в рейсі автобус ламається (або гравець його розбив), диспетчер присилає підмінний
автобус того ж класу, пасажири пересідають, рейс іде далі; (2) **контроль квитків**: інколи в автобус сідають контролери, а
рішення водія (недопродані квитки, зачинені двері) мають наслідки. Квитки не повинні затягувати зупинку.

## Що знайдено в грі (Lua автобуса, `lua/vehicle`, гра 0.40)
- **Двигун**: `powertrain.getDevices()` → пристрої з `type` `combustionEngine` / `electricMotor`. У кожного є
  `outputTorqueState` (множник моменту; ним гра сама ріже момент при пошкодженні: `scaleOutputTorque`, `disable`, `lockUp`) і
  `setTempRevLimiter(av)` / `resetTempRevLimiter()` (тимчасовий обмежувач обертів, `maxAV` — верх). Аварійний режим = момент
  35 % і оберти до 55 % — повністю зворотний: старі значення зберігаються й повертаються.
- **Шина**: у `wheels.lua` є власний механізм проколу гри (шип-стрічка): `wd.isPunctured = true`, `wd.punctureLeakRate`
  (Па/с, гра ставить 20000), звук `wd.tirePunctureSoundEvent`, тиск через `obj:getGroupPressure / setGroupPressure`
  (`v.data.pressureGroups[wd.pressureGroup]`), коли тиск дійде до мінімуму — гра сама викликає `beamstate.deflateTire`.
  Ми вмикаємо цей самий прокол із повільним витоком 1500 Па/с (≈ хвилина). Зворотність часткова: витік зупиняється й тиск
  повертається, але вже пом'якшені грою балки шини лишаються такими до ремонту гри (reset). Зламаний автобус однаково
  прибирається.
- **Пошкодження (GE-бік, без жодних команд автобусу)**: автобус щокадру шле `map.objectData(id, …, beamstate.damage)`, тож у
  GE є `map.objects[id].damage` = `obj:getDissipatedEnergy() + damageExt` (Дж, енергія, яку поглинув кузов; спущена шина +1000).
  Трафік гри вважає 500 «великим» для легковика. Там же `map.objects[id].dirVecUp` (перекидання).
- **Педаль газу**: `electrics.values.throttle_input` (і `throttle`) через `core_vehicleBridge.registerValueChangeNotification` /
  `getCachedVehicleData` (як двері й поворотники).
- **Зміна авто**: `onVehicleSwitched(oldId, newId, player)` (lua/ge/main.lua → `extensions.hook`). `core_vehicles.cloneCurrent`
  бере конфіг як `veh.partConfig` (шлях `.pc` або серіалізована таблиця) — так само беремо «той самий автобус».

## Як зроблено
### A. Поломка і підмінний автобус
- `breakdown.lua` (чиста логіка, тести `tests/test_breakdown.lua`):
  - **несправність** — подія диспетчера: шанс 5 % на рейс, з сіда (той самий рейс — та сама подія), між двома зупинками
    (120–500 м після зупинки, не далі 60 % відрізка), щонайменше 3 зупинки попереду; 65 % двигун, 35 % прокол;
  - **пошкодження** — з початку рейсу кузов поглинув ≥ 120 кДж (≈ 12-тонний автобус, що зупинився об стіну з ~16 км/год;
    після reset лічба йде від нового рівня), або автобус лежить на боці (up.z < 0,35 три секунди), або газ ≥ 60 % і швидкість
    < 0,5 м/с 15 с поза зупинкою з зачиненими дверима (застряг / мертвий двигун);
  - далі: HUD «Зупиніться на найближчій зупинці або в безпечному місці» + кнопка «Викликати диспетчера»; без кнопки виклик
    іде сам, коли автобус простояв 5 с;
  - підмінний їде 8–20 хв часу гри; гравець чекає щонайбільше 20 с, решту перемотано (годинник рейсу стрибає на час
    прибуття: запізнення рахується як завжди);
  - максимум 2 заміни за рейс; бали: несправність — нотатка «Автобус зламався: замінено» без штрафу; пошкодження —
    «Автобус пошкоджено: замінено», −15 балів (сервіс −0,06).
- `breakrun.lua` (гра): кладе несправність у автобус (`world.busFault` → `lua/vehicle/extensions/earthBusRoutes/busfault.lua`,
  розширення автобуса, вантажиться лише при події), читає пошкодження (`world.vehicleHealth`), обирає підмінний автобус
  (`fleetcat.build(world.busConfigs())` раз за сесію → `fleetcat.pick` того ж класу й коробки, інший ніж зламаний, з
  урахуванням оператора й країни; якщо каталог автобуса не знає — та сама модель і `partConfig`), ставить його
  (`world.spawnParkedBus`) у кишеню зупинки (на зупинці або коли наступна ближче 70 м, `duty.swapSpot`) або на 30 м попереду
  у смузі (`markers.zone`), гравця — пішки поруч зі зламаним автобусом з боку бордюру (`world.startWalking`, зламаний
  лишається). Поки гравець іде, рейс стоїть, іде лише його годинник; над новим автобусом номер. Коли гравець сів —
  `t.veh`, двері, поворотники, табло автобуса переходять на новий, пасажири (`t.onboard`) ті самі; у наряді новий автобус
  стає автобусом цієї частини наряду (`sh.vehId`, `sh.veh`, `sh.busNo`). Зламаний прибирається, щойно гравець його не бачить.
  Без пішого режиму або якщо спавн не вдався — `world.replaceBus` на місці. Якщо підмінного дати не вдалося — несправність
  знімається, рейс іде далі цим автобусом; якщо новий автобус зник, поки гравець ішов, — рейс завершується.
  Рейс, що закінчився до заміни, знімає несправність з автобуса (аддон ніколи не лишає автобус «кульгавим»).
- `main.lua`: `onVehicleSwitched` більше не скасовує рейс, коли гравець пересідає в підмінний (або йде пішки до нього), і
  коли після зміни він знову в автобусі рейсу. Будь-яке інше авто, як і раніше, скасовує рейс.
- Обидві причини — під опцією «події диспетчера» (вимкнена — нічого не ламається).

### B. Контроль квитків
- `inspection.lua` (чиста логіка, тести `tests/test_inspection.lua`), викликається з `dispatch.lua` (start / step / leave):
  - на лініях, де квитки продає водій: останній продаж тепер **доходить до кінця, поки двері відчинені** (раніше таймер
    продажу зависав, і HUD показував «Продаж квитків…» до від'їзду). Якщо водій зачинив двері й поїхав посеред продажу —
    цей пасажир їде без квитка (детерміновано: останні, хто зайшов), його ціна виходить з виручки; підказка «Зачиніть двері»
    не з'являється, поки йде продаж. Зупинка від цього не довшає;
  - на міських лініях (валідатори) частка «зайців» з сіда: 4 % (нічні 6 %), регіональні — 0;
  - контролери: шанс на рейс 30 % міські, 20 % нічні, 15 % регіональні; сідають на зупинці, їдуть 2–4 зупинки, виходять
    не пізніше передостанньої (а як їхню зупинку проїхали — на кінцевій). Радіо: «На зупинці X зайшли контролери» →
    «Контролери вийшли: оштрафовано N» / «квитки були в усіх»; на LED-табло HUD прапорець «Контроль квитків»;
  - кожен штраф = 20 тарифів у виручку перевізника (`scoring.fine`, `counts.fines`); кожен пасажир, якого **водій** пустив без
    квитка й якого знайшли, — −5 балів (сервіс −0,02, до 5 осіб), нотатка «Пасажири без квитків»; за «зайців» водій не
    відповідає;
  - лише коли увімкнені і «події диспетчера», і «квитки».

## Файли
Нові: `breakdown.lua`, `breakrun.lua`, `inspection.lua`, `lua/vehicle/extensions/earthBusRoutes/busfault.lua`,
`tests/test_breakdown.lua`, `tests/test_breakrun.lua`, `tests/test_inspection.lua`. Змінені: `main.lua` (require, 1 рядок у
`tripFrame`, `hudOf`, `onPreRender`, `onUpdate`, `onVehicleSwitched`, `attach`), `trip.lua` (1 рядок у `serve`),
`dispatch.lua` (3 виклики), `scoring.lua` (`unpaid`, `fine`), `world.lua` (розділ «a bus that breaks down»), HUD `app.vue`
(смуга поломки з кнопкою, прапорець на табло, «зачиніть двері» не під час продажу), мови HUD/меню/тостів (13),
`tools/preview/mocks.js` + 4 знімки в `docs/shots`.

## Перевірено
Lua 520/520 (було 497; нові 23), Python 196, переклади 13 мов, `app.vue` компілюється, знімки HUD
(`hud-breakdown`, `hud-breakdowncalled`, `hud-breakdownwalk`, `hud-inspection`), zip зібрано.

## НЕ перевірено в грі
- що `map.objects[id].damage` автобуса в звичайній їзді (ями, бордюри Earth) лишається біля 0, і чи поріг 120 кДж справді
  «сильно розбитий» (може, треба більше/менше);
- `throttle_input` через vehicle bridge у citybus і модах;
- `busfault.lua`: аварійний режим (`outputTorqueState`, `setTempRevLimiter`) на дизелі й електробусі; чи правильно вибрано
  задню шину (`v.data.nodes[node1].pos.y`), звук і швидкість витоку, поведінка автобуса з проколом;
- спавн підмінного в смузі на 30 м попереду (чи не на зустрічній / у будинку; лівосторонній рух не врахований, як і для
  кишень зупинок), пішки з BeamNG.Earth, `onVehicleSwitched` під час `replaceVehicle`;
- що зламаний автобус зникає поза полем зору, а не на очах;
- `world.busConfigs()` у рейсі (перший виклик читає всі моделі — можлива пауза ~1 с у момент прибуття підмінного).

## Ризики
- Гілка змінює спільні `main.lua`, `trip.lua` (`serve`), `dispatch.lua`, `scoring.lua`, HUD `app.vue` і всі мовні файли:
  при злитті з plan011/plan012 можливі текстові конфлікти в кінці мовних блоків.
- `inspection.lua` визначає тих, хто зайшов на зупинці, як останні `t.lastBoard` записів `t.onboard` і вміє читати
  пасажира-таблицю (`.dest` / `.to`): якщо plan011 змінить `t.onboard` інакше, треба перевірити.
- Робочі копії мовних файлів і кількох Lua тепер з LF (git нормалізує; у коміті різниці немає).

## CHANGELOG
- **A bus can break down, and the dispatcher sends a replacement** (plan 013, `docs/new/013_breakdown-inspection_2026-11-30.md`). Rarely (about one trip in twenty, with the dispatcher's events on) the bus develops a real fault between two stops: the engine goes into limp mode (a third of its torque, the revs held low) or a rear tyre gets a slow puncture (the game's own puncture, losing air over about a minute). A bus you crashed badly (the body took over 120 kJ since the trip began), that lies on its side or that does not move with the throttle down for 15 s counts as broken down too. The HUD tells you to stop at the next stop or a safe place; press "Call the dispatcher" or just stand 5 s. The replacement takes 8-20 minutes of the game's time (you wait at most 20 s, the rest is wound forward, so the delay counts as usual): a bus of the same class as yours from the buses installed (another one when there is one), parked in the bay of the stop or 30 m ahead in the lane, its number over it. You get out beside the broken bus and walk to it with the passengers; get in and the trip goes on from where it was (in a duty the new bus is the duty's bus from then on). The broken bus goes once you cannot see it. A fault costs no points (note "Bus broke down: replaced"); a crash costs 15 ("Bus damaged: replaced"). Where walking or the parked spawn fails, your bus is replaced where it stands. Changing into the replacement no longer cancels the trip. Not tried in the game yet.
- **Ticket inspectors** board some trips (about a third of city trips, fewer on regional lines; with the dispatcher's events and the tickets on), ride 2-4 stops and get off; the dispatcher says so and the LED board shows "Ticket inspection". On city lines a few passengers never validate; on lines where you sell tickets, a sale is now finished while the doors stay open, and leaving before it is done lets that passenger ride without a ticket (and its price is not in the till; "Close the doors" waits for the sale). Every fine is 20 fares for the operator; every passenger you let on without a ticket whom they find costs you 5 points ("Passengers without tickets"). Stops take no longer than before.
