-- The texts the Lua side shows to the player itself (the toasts of the game's message area), in the languages of the add-on.
-- The menu and the HUD have their own packs (ui/.../lang/<code>.js); the same 13 codes. The language is the one the player
-- chose in the menu (the menu tells us: main.uiLang, kept in /settings/earthBusRoutes/lang.json), else the game's interface
-- language (settings uiLanguage), else English. A text a language lacks falls back to English. {name}-style placeholders.
-- Pure but for the file and the game setting, both behind pcall: the tests run it.
local M = {}

M.CODES = { 'en', 'uk', 'de', 'es', 'fr', 'ja', 'ko', 'pl', 'pt_BR', 'pt_PT', 'ru', 'zh_Hans', 'zh_Hant' }
M.PATH = '/settings/earthBusRoutes/lang.json'

local PACKS = {
  en = {
    mkWaiting = '{n} waiting',
    mkMissed = 'missed',
    needsEarth = 'Earth Bus Routes needs BeamNG.Earth: {reason}',
    gps = 'GPS: {name}',
    taking = 'Taking you to {name}…',
    hudAdded = 'Bus HUD added to your UI layout. Move or remove it in Esc > UI Apps.',
    driveTo = 'Drive to {name}: the trip begins there.',
    cancelled = 'Cancelled',
    couldNotStart = 'Could not start: {why}',
    tripCancelled = 'Trip cancelled',
    missedStop = 'Missed stop: {name}',
    cancelledVehicle = 'Trip cancelled: you changed vehicle',
    driveCancelledTeleport = 'Drive-to-start cancelled: you were teleported',
    cancelledTeleport = 'Trip cancelled: you were teleported',
    serviceRun = 'Service run from {depot} to {stop}: the trip begins there.',
    noNextTrip = 'The dispatcher could not give you the next trip: the shift ends.',
    shiftNext = 'Shift: trip {n} done. Next: {ref} to {to} at {time}',
    shiftWound = ' (the clock moved on to {time})',
    shiftDropped = 'The shift was dropped because of an error.',
    shiftEnded = 'Shift ended',
    shiftEndedTeleport = 'Shift ended: you were teleported',
    voiceLoading = 'Loading the announcer voice (first time only)…',
    voiceFailed = 'The announcer voice could not be loaded: no announcements on this trip.',
    dutyBus = 'Duty: your bus is No. {no}, {name}.',
    dutySwap = 'Bus change: take No. {no}, {name}.',
    dutyBusFailed = 'The bus could not be given ({why}): the duty goes on in this vehicle.',
    dutyHome = 'Duty over: drive back to {place}.',
  },
  uk = {
    mkWaiting = 'чекає {n}',
    mkMissed = 'пропущено',
    needsEarth = 'Earth Bus Routes потребує BeamNG.Earth: {reason}',
    gps = 'GPS: {name}',
    taking = 'Переношу вас до {name}…',
    hudAdded = 'Автобусний HUD додано до вашого інтерфейсу. Перемістити чи прибрати: Esc > UI Apps.',
    driveTo = 'Їдьте до {name}: рейс починається там.',
    cancelled = 'Скасовано',
    couldNotStart = 'Не вдалося почати: {why}',
    tripCancelled = 'Рейс скасовано',
    missedStop = 'Пропущено зупинку: {name}',
    cancelledVehicle = 'Рейс скасовано: ви змінили транспорт',
    driveCancelledTeleport = 'Проїзд до початку скасовано: вас телепортовано',
    cancelledTeleport = 'Рейс скасовано: вас телепортовано',
    serviceRun = 'Службовий рейс з {depot} до {stop}: рейс починається там.',
    noNextTrip = 'Диспетчер не зміг дати наступний рейс: зміна закінчується.',
    shiftNext = 'Зміна: рейс {n} завершено. Далі: {ref} до {to} о {time}',
    shiftWound = ' (годинник переведено на {time})',
    shiftDropped = 'Зміну скинуто через помилку.',
    shiftEnded = 'Зміну завершено',
    shiftEndedTeleport = 'Зміну завершено: вас телепортовано',
    voiceLoading = 'Завантажую голос інформатора (лише вперше)…',
    voiceFailed = 'Не вдалося завантажити голос інформатора: у цьому рейсі без оголошень.',
    dutyBus = 'Наряд: ваш автобус № {no}, {name}.',
    dutySwap = 'Заміна автобуса: беріть № {no}, {name}.',
    dutyBusFailed = 'Не вдалося видати автобус ({why}): наряд триває на цій машині.',
    dutyHome = 'Наряд завершено: поверніться на {place}.',
  },
  de = {
    mkWaiting = '{n} warten',
    mkMissed = 'verpasst',
    needsEarth = 'Earth Bus Routes braucht BeamNG.Earth: {reason}',
    gps = 'GPS: {name}',
    taking = 'Du wirst nach {name} gebracht…',
    hudAdded = 'Bus-HUD zu deinem UI-Layout hinzugefügt. Verschieben oder entfernen unter Esc > UI-Apps.',
    driveTo = 'Fahre zu {name}: Dort beginnt die Fahrt.',
    cancelled = 'Abgebrochen',
    couldNotStart = 'Start nicht möglich: {why}',
    tripCancelled = 'Fahrt abgebrochen',
    missedStop = 'Haltestelle verpasst: {name}',
    cancelledVehicle = 'Fahrt abgebrochen: Fahrzeug gewechselt',
    driveCancelledTeleport = 'Anfahrt zum Start abgebrochen: Du wurdest teleportiert',
    cancelledTeleport = 'Fahrt abgebrochen: Du wurdest teleportiert',
    serviceRun = 'Dienstfahrt von {depot} nach {stop}: Dort beginnt die Fahrt.',
    noNextTrip = 'Die Disposition konnte dir keine nächste Fahrt geben: Die Schicht endet.',
    shiftNext = 'Schicht: Fahrt {n} beendet. Als Nächstes: {ref} nach {to} um {time}',
    shiftWound = ' (die Uhr wurde auf {time} gestellt)',
    shiftDropped = 'Die Schicht wurde wegen eines Fehlers verworfen.',
    shiftEnded = 'Schicht beendet',
    shiftEndedTeleport = 'Schicht beendet: Du wurdest teleportiert',
    voiceLoading = 'Lade die Ansagestimme (nur beim ersten Mal)…',
    voiceFailed = 'Die Ansagestimme konnte nicht geladen werden: keine Ansagen auf dieser Fahrt.',
    dutyBus = 'Dienst: Ihr Bus ist Nr. {no}, {name}.',
    dutySwap = 'Buswechsel: nehmen Sie Nr. {no}, {name}.',
    dutyBusFailed = 'Der Bus konnte nicht ausgegeben werden ({why}): der Dienst geht mit diesem Fahrzeug weiter.',
    dutyHome = 'Dienst beendet: fahren Sie zurück nach {place}.',
  },
  es = {
    mkWaiting = '{n} esperan',
    mkMissed = 'omitida',
    needsEarth = 'Earth Bus Routes necesita BeamNG.Earth: {reason}',
    gps = 'GPS: {name}',
    taking = 'Te llevamos a {name}…',
    hudAdded = 'HUD del autobús añadido a tu interfaz. Muévelo o quítalo en Esc > Apps de IU.',
    driveTo = 'Conduce hasta {name}: allí empieza el viaje.',
    cancelled = 'Cancelado',
    couldNotStart = 'No se pudo empezar: {why}',
    tripCancelled = 'Viaje cancelado',
    missedStop = 'Parada omitida: {name}',
    cancelledVehicle = 'Viaje cancelado: cambiaste de vehículo',
    driveCancelledTeleport = 'Trayecto al inicio cancelado: te teletransportaron',
    cancelledTeleport = 'Viaje cancelado: te teletransportaron',
    serviceRun = 'Viaje en vacío de {depot} a {stop}: allí empieza el viaje.',
    noNextTrip = 'El despachador no pudo darte el siguiente viaje: el turno termina.',
    shiftNext = 'Turno: viaje {n} terminado. Siguiente: {ref} a {to} a las {time}',
    shiftWound = ' (el reloj avanzó a las {time})',
    shiftDropped = 'El turno se descartó por un error.',
    shiftEnded = 'Turno terminado',
    shiftEndedTeleport = 'Turno terminado: te teletransportaron',
    voiceLoading = 'Descargando la voz del anunciador (solo la primera vez)…',
    voiceFailed = 'No se pudo descargar la voz: sin anuncios en este viaje.',
    dutyBus = 'Servicio: su autobús es el n.º {no}, {name}.',
    dutySwap = 'Cambio de autobús: tome el n.º {no}, {name}.',
    dutyBusFailed = 'No se pudo asignar el autobús ({why}): el servicio sigue con este vehículo.',
    dutyHome = 'Servicio terminado: vuelva a {place}.',
  },
  fr = {
    mkWaiting = '{n} attendent',
    mkMissed = 'manqué',
    needsEarth = 'Earth Bus Routes a besoin de BeamNG.Earth : {reason}',
    gps = 'GPS : {name}',
    taking = 'Vous êtes emmené à {name}…',
    hudAdded = 'HUD du bus ajouté à votre interface. Déplacez-le ou retirez-le dans Échap > Applis UI.',
    driveTo = 'Allez à {name} : la course commence là.',
    cancelled = 'Annulé',
    couldNotStart = 'Démarrage impossible : {why}',
    tripCancelled = 'Course annulée',
    missedStop = 'Arrêt manqué : {name}',
    cancelledVehicle = 'Course annulée : vous avez changé de véhicule',
    driveCancelledTeleport = 'Trajet vers le départ annulé : vous avez été téléporté',
    cancelledTeleport = 'Course annulée : vous avez été téléporté',
    serviceRun = 'Trajet à vide de {depot} à {stop} : la course commence là.',
    noNextTrip = 'Le régulateur n’a pas pu vous donner la course suivante : le service se termine.',
    shiftNext = 'Service : course {n} terminée. Suivante : {ref} vers {to} à {time}',
    shiftWound = ' (l’horloge est passée à {time})',
    shiftDropped = 'Le service a été abandonné à cause d’une erreur.',
    shiftEnded = 'Service terminé',
    shiftEndedTeleport = 'Service terminé : vous avez été téléporté',
    voiceLoading = 'Téléchargement de la voix des annonces (la première fois seulement)…',
    voiceFailed = 'La voix des annonces n\'a pas pu être chargée : pas d\'annonces sur ce trajet.',
    dutyBus = 'Service : votre bus est le n° {no}, {name}.',
    dutySwap = 'Changement de bus : prenez le n° {no}, {name}.',
    dutyBusFailed = 'Le bus n\'a pas pu être attribué ({why}) : le service continue avec ce véhicule.',
    dutyHome = 'Service terminé : retournez à {place}.',
  },
  ja = {
    mkWaiting = '{n}人待ち',
    mkMissed = '通過',
    needsEarth = 'Earth Bus Routes には BeamNG.Earth が必要です: {reason}',
    gps = 'GPS: {name}',
    taking = '{name} へ移動します…',
    hudAdded = 'バスHUDをUIレイアウトに追加しました。Esc > UIアプリで移動・削除できます。',
    driveTo = '{name} まで走行してください。便はそこから始まります。',
    cancelled = 'キャンセルしました',
    couldNotStart = '開始できません: {why}',
    tripCancelled = '便をキャンセルしました',
    missedStop = 'バス停を通過しました: {name}',
    cancelledVehicle = '便をキャンセルしました: 車両を変更しました',
    driveCancelledTeleport = '出発地への回送をキャンセルしました: テレポートされました',
    cancelledTeleport = '便をキャンセルしました: テレポートされました',
    serviceRun = '{depot} から {stop} への回送: 便はそこから始まります。',
    noNextTrip = '運行管理から次の便を受け取れませんでした。乗務を終了します。',
    shiftNext = '乗務: {n} 便が完了。次: {ref} {to} 行き {time} 発',
    shiftWound = '（時計を {time} に進めました）',
    shiftDropped = 'エラーのため乗務を中止しました。',
    shiftEnded = '乗務を終了しました',
    shiftEndedTeleport = '乗務を終了しました: テレポートされました',
    voiceLoading = 'アナウンスの音声をダウンロード中です（初回のみ）…',
    voiceFailed = 'アナウンスの音声を読み込めませんでした。この運行ではアナウンスなしです。',
    dutyBus = '勤務：あなたのバスは {no} 号車、{name} です。',
    dutySwap = '車両交代：{no} 号車、{name} に乗り換えてください。',
    dutyBusFailed = 'バスを割り当てられませんでした（{why}）。この車両で勤務を続けます。',
    dutyHome = '勤務終了：{place} へ戻ってください。',
  },
  ko = {
    mkWaiting = '{n}명 대기',
    mkMissed = '놓침',
    needsEarth = 'Earth Bus Routes에는 BeamNG.Earth가 필요합니다: {reason}',
    gps = 'GPS: {name}',
    taking = '{name}(으)로 이동합니다…',
    hudAdded = '버스 HUD를 UI 레이아웃에 추가했습니다. Esc > UI 앱에서 옮기거나 제거할 수 있습니다.',
    driveTo = '{name}(으)로 가세요. 운행은 그곳에서 시작됩니다.',
    cancelled = '취소됨',
    couldNotStart = '시작할 수 없음: {why}',
    tripCancelled = '운행 취소됨',
    missedStop = '정류장 통과: {name}',
    cancelledVehicle = '운행 취소됨: 차량을 바꿨습니다',
    driveCancelledTeleport = '출발지 이동 취소됨: 순간이동되었습니다',
    cancelledTeleport = '운행 취소됨: 순간이동되었습니다',
    serviceRun = '{depot}에서 {stop}까지 회송: 운행은 그곳에서 시작됩니다.',
    noNextTrip = '배차 담당이 다음 운행을 주지 못했습니다. 근무가 끝납니다.',
    shiftNext = '근무: {n}번째 운행 완료. 다음: {ref}번, {to}행, {time}',
    shiftWound = ' (시계가 {time}(으)로 넘어갔습니다)',
    shiftDropped = '오류로 근무가 중단되었습니다.',
    shiftEnded = '근무 종료',
    shiftEndedTeleport = '근무 종료: 순간이동되었습니다',
    voiceLoading = '안내 방송 음성을 내려받는 중입니다(처음 한 번만)…',
    voiceFailed = '안내 방송 음성을 불러오지 못했습니다. 이번 운행에는 안내 방송이 없습니다.',
    dutyBus = '근무: 배정된 버스는 {no}번, {name}입니다.',
    dutySwap = '차량 교대: {no}번, {name}에 탑승하세요.',
    dutyBusFailed = '버스를 배정하지 못했습니다({why}). 이 차량으로 근무를 계속합니다.',
    dutyHome = '근무 종료: {place}(으)로 돌아가세요.',
  },
  pl = {
    mkWaiting = 'czeka {n}',
    mkMissed = 'pominięty',
    needsEarth = 'Earth Bus Routes wymaga BeamNG.Earth: {reason}',
    gps = 'GPS: {name}',
    taking = 'Przenoszę cię do: {name}…',
    hudAdded = 'HUD autobusu dodany do twojego interfejsu. Przesuń lub usuń go w Esc > Aplikacje UI.',
    driveTo = 'Jedź do: {name}. Tam zaczyna się kurs.',
    cancelled = 'Anulowano',
    couldNotStart = 'Nie można rozpocząć: {why}',
    tripCancelled = 'Kurs anulowany',
    missedStop = 'Pominięty przystanek: {name}',
    cancelledVehicle = 'Kurs anulowany: zmieniono pojazd',
    driveCancelledTeleport = 'Dojazd na start anulowany: zostałeś przeniesiony',
    cancelledTeleport = 'Kurs anulowany: zostałeś przeniesiony',
    serviceRun = 'Przejazd serwisowy z {depot} do {stop}: tam zaczyna się kurs.',
    noNextTrip = 'Dyspozytor nie mógł dać ci kolejnego kursu: zmiana się kończy.',
    shiftNext = 'Zmiana: kurs {n} zakończony. Następny: {ref} do {to} o {time}',
    shiftWound = ' (zegar przeskoczył na {time})',
    shiftDropped = 'Zmiana została porzucona z powodu błędu.',
    shiftEnded = 'Zmiana zakończona',
    shiftEndedTeleport = 'Zmiana zakończona: zostałeś przeniesiony',
    voiceLoading = 'Pobieram głos zapowiedzi (tylko za pierwszym razem)…',
    voiceFailed = 'Nie udało się pobrać głosu zapowiedzi: w tym kursie bez zapowiedzi.',
    dutyBus = 'Służba: twój autobus to nr {no}, {name}.',
    dutySwap = 'Zmiana autobusu: weź nr {no}, {name}.',
    dutyBusFailed = 'Nie udało się przydzielić autobusu ({why}): służba trwa w tym pojeździe.',
    dutyHome = 'Koniec służby: wróć do {place}.',
  },
  pt_BR = {
    mkWaiting = '{n} esperando',
    mkMissed = 'perdida',
    needsEarth = 'O Earth Bus Routes precisa do BeamNG.Earth: {reason}',
    gps = 'GPS: {name}',
    taking = 'Levando você para {name}…',
    hudAdded = 'HUD do ônibus adicionado ao seu layout de UI. Mova ou remova em Esc > Apps de UI.',
    driveTo = 'Dirija até {name}: a viagem começa lá.',
    cancelled = 'Cancelado',
    couldNotStart = 'Não foi possível iniciar: {why}',
    tripCancelled = 'Viagem cancelada',
    missedStop = 'Parada perdida: {name}',
    cancelledVehicle = 'Viagem cancelada: você trocou de veículo',
    driveCancelledTeleport = 'Deslocamento até o início cancelado: você foi teletransportado',
    cancelledTeleport = 'Viagem cancelada: você foi teletransportado',
    serviceRun = 'Viagem de serviço de {depot} até {stop}: a viagem começa lá.',
    noNextTrip = 'O despachante não conseguiu dar a próxima viagem: o turno termina.',
    shiftNext = 'Turno: viagem {n} concluída. Próxima: {ref} para {to} às {time}',
    shiftWound = ' (o relógio avançou para {time})',
    shiftDropped = 'O turno foi descartado por causa de um erro.',
    shiftEnded = 'Turno encerrado',
    shiftEndedTeleport = 'Turno encerrado: você foi teletransportado',
    voiceLoading = 'Baixando a voz do anunciador (só na primeira vez)…',
    voiceFailed = 'Não foi possível baixar a voz: sem anúncios nesta viagem.',
    dutyBus = 'Escala: seu ônibus é o nº {no}, {name}.',
    dutySwap = 'Troca de ônibus: pegue o nº {no}, {name}.',
    dutyBusFailed = 'Não foi possível entregar o ônibus ({why}): a escala segue neste veículo.',
    dutyHome = 'Escala encerrada: volte para {place}.',
  },
  pt_PT = {
    mkWaiting = '{n} à espera',
    mkMissed = 'falhada',
    needsEarth = 'O Earth Bus Routes precisa do BeamNG.Earth: {reason}',
    gps = 'GPS: {name}',
    taking = 'A levá-lo para {name}…',
    hudAdded = 'HUD do autocarro adicionado ao seu esquema de IU. Mova-o ou remova-o em Esc > Apps de IU.',
    driveTo = 'Conduza até {name}: a viagem começa lá.',
    cancelled = 'Cancelado',
    couldNotStart = 'Não foi possível iniciar: {why}',
    tripCancelled = 'Viagem cancelada',
    missedStop = 'Paragem falhada: {name}',
    cancelledVehicle = 'Viagem cancelada: mudou de veículo',
    driveCancelledTeleport = 'Deslocação até ao início cancelada: foi teletransportado',
    cancelledTeleport = 'Viagem cancelada: foi teletransportado',
    serviceRun = 'Viagem de serviço de {depot} até {stop}: a viagem começa lá.',
    noNextTrip = 'O despachante não conseguiu dar a próxima viagem: o turno termina.',
    shiftNext = 'Turno: viagem {n} concluída. Seguinte: {ref} para {to} às {time}',
    shiftWound = ' (o relógio avançou para {time})',
    shiftDropped = 'O turno foi descartado devido a um erro.',
    shiftEnded = 'Turno terminado',
    shiftEndedTeleport = 'Turno terminado: foi teletransportado',
    voiceLoading = 'A descarregar a voz do anunciador (só da primeira vez)…',
    voiceFailed = 'Não foi possível descarregar a voz: sem anúncios nesta viagem.',
    dutyBus = 'Serviço: o seu autocarro é o n.º {no}, {name}.',
    dutySwap = 'Troca de autocarro: apanhe o n.º {no}, {name}.',
    dutyBusFailed = 'Não foi possível atribuir o autocarro ({why}): o serviço continua neste veículo.',
    dutyHome = 'Serviço terminado: regresse a {place}.',
  },
  ru = {
    mkWaiting = 'ждут {n}',
    mkMissed = 'пропущена',
    needsEarth = 'Earth Bus Routes нужен BeamNG.Earth: {reason}',
    gps = 'GPS: {name}',
    taking = 'Переношу вас к: {name}…',
    hudAdded = 'Автобусный HUD добавлен в ваш интерфейс. Переместить или убрать: Esc > UI Apps.',
    driveTo = 'Езжайте к: {name}. Рейс начинается там.',
    cancelled = 'Отменено',
    couldNotStart = 'Не удалось начать: {why}',
    tripCancelled = 'Рейс отменён',
    missedStop = 'Пропущена остановка: {name}',
    cancelledVehicle = 'Рейс отменён: вы сменили транспорт',
    driveCancelledTeleport = 'Проезд к началу отменён: вас телепортировали',
    cancelledTeleport = 'Рейс отменён: вас телепортировали',
    serviceRun = 'Служебный рейс из {depot} до {stop}: рейс начинается там.',
    noNextTrip = 'Диспетчер не смог дать следующий рейс: смена заканчивается.',
    shiftNext = 'Смена: рейс {n} завершён. Далее: {ref} до {to} в {time}',
    shiftWound = ' (часы переведены на {time})',
    shiftDropped = 'Смена сброшена из-за ошибки.',
    shiftEnded = 'Смена завершена',
    shiftEndedTeleport = 'Смена завершена: вас телепортировали',
    voiceLoading = 'Загружаю голос информатора (только в первый раз)…',
    voiceFailed = 'Не удалось загрузить голос информатора: в этом рейсе без объявлений.',
    dutyBus = 'Наряд: ваш автобус № {no}, {name}.',
    dutySwap = 'Смена автобуса: берите № {no}, {name}.',
    dutyBusFailed = 'Не удалось выдать автобус ({why}): наряд продолжается на этой машине.',
    dutyHome = 'Наряд завершён: вернитесь на {place}.',
  },
  zh_Hans = {
    mkWaiting = '{n} 人等候',
    mkMissed = '错过',
    needsEarth = 'Earth Bus Routes 需要 BeamNG.Earth：{reason}',
    gps = 'GPS：{name}',
    taking = '正在送你前往 {name}…',
    hudAdded = '公交 HUD 已添加到你的界面布局。可在 Esc > UI 应用 中移动或移除。',
    driveTo = '请驶往 {name}：行程从那里开始。',
    cancelled = '已取消',
    couldNotStart = '无法开始：{why}',
    tripCancelled = '行程已取消',
    missedStop = '错过站点：{name}',
    cancelledVehicle = '行程已取消：你更换了车辆',
    driveCancelledTeleport = '前往起点已取消：你被传送了',
    cancelledTeleport = '行程已取消：你被传送了',
    serviceRun = '从 {depot} 到 {stop} 的空驶：行程从那里开始。',
    noNextTrip = '调度员无法给你下一个行程：班次结束。',
    shiftNext = '班次：第 {n} 个行程完成。下一个：{ref} 路开往 {to}，{time}',
    shiftWound = '（时钟已调到 {time}）',
    shiftDropped = '由于出错，班次已放弃。',
    shiftEnded = '班次结束',
    shiftEndedTeleport = '班次结束：你被传送了',
    voiceLoading = '正在下载报站语音（仅首次）…',
    voiceFailed = '无法加载报站语音：本次行程不报站。',
    dutyBus = '班次：你的车是 {no} 号，{name}。',
    dutySwap = '换车：请换乘 {no} 号，{name}。',
    dutyBusFailed = '无法分配车辆（{why}）：继续使用当前车辆执勤。',
    dutyHome = '班次结束：请返回{place}。',
  },
  zh_Hant = {
    mkWaiting = '{n} 人等候',
    mkMissed = '錯過',
    needsEarth = 'Earth Bus Routes 需要 BeamNG.Earth：{reason}',
    gps = 'GPS：{name}',
    taking = '正在送你前往 {name}…',
    hudAdded = '公車 HUD 已加入你的介面配置。可在 Esc > UI 應用程式 中移動或移除。',
    driveTo = '請駛往 {name}：行程從那裡開始。',
    cancelled = '已取消',
    couldNotStart = '無法開始：{why}',
    tripCancelled = '行程已取消',
    missedStop = '錯過站點：{name}',
    cancelledVehicle = '行程已取消：你更換了車輛',
    driveCancelledTeleport = '前往起點已取消：你被傳送了',
    cancelledTeleport = '行程已取消：你被傳送了',
    serviceRun = '從 {depot} 到 {stop} 的空車行駛：行程從那裡開始。',
    noNextTrip = '調度員無法給你下一個行程：班次結束。',
    shiftNext = '班次：第 {n} 個行程完成。下一個：{ref} 路開往 {to}，{time}',
    shiftWound = '（時鐘已調到 {time}）',
    shiftDropped = '由於發生錯誤，班次已放棄。',
    shiftEnded = '班次結束',
    shiftEndedTeleport = '班次結束：你被傳送了',
    voiceLoading = '正在下載報站語音（僅首次）…',
    voiceFailed = '無法載入報站語音：本次行程不報站。',
    dutyBus = '班次：你的車是 {no} 號，{name}。',
    dutySwap = '換車：請換乘 {no} 號，{name}。',
    dutyBusFailed = '無法分配車輛（{why}）：繼續使用目前車輛執勤。',
    dutyHome = '班次結束：請返回{place}。',
  },
}
M.PACKS = PACKS

local chosen = nil           -- the menu's choice: a code, or nil for the game's language ("auto")

local function isCode(c)
  for _, k in ipairs(M.CODES) do if k == c then return true end end
  return false
end
M.isCode = isCode

-- A language tag of the game ("de_DE", "zh-Hans", "es-419", "pt-BR") -> one of our codes, or nil (as langs.js fromTag)
function M.fromTag(tag)
  local s = tostring(tag or ''):gsub('_', '-'):lower()
  if s == '' then return nil end
  if s:sub(1, 2) == 'zh' then return (s:find('hant', 1, true) or s:find('-tw', 1, true) or s:find('-hk', 1, true) or s:find('-mo', 1, true)) and 'zh_Hant' or 'zh_Hans' end
  if s:sub(1, 2) == 'pt' then return s:find('^pt%-pt') and 'pt_PT' or 'pt_BR' end
  local two = s:sub(1, 2)
  if two == 'be' then return 'uk' end
  return isCode(two) and two or nil
end

-- The language in use: the menu's choice, else the game's interface language, else English
function M.lang()
  if chosen then return chosen end
  local st = rawget(_G, 'settings')
  if st and st.getValue then
    local ok, v = pcall(st.getValue, 'uiLanguage')
    if ok then
      local c = M.fromTag(v)
      if c then return c end
    end
  end
  return 'en'
end

-- code: one of the codes, or 'auto' / nil: the game's language. Kept in a file (the menu tells us on each opening).
function M.set(code, noSave)
  local new = isCode(code) and code or nil
  if new == chosen then return end
  chosen = new
  if noSave then return end
  local w = rawget(_G, 'jsonWriteFile')
  if w then pcall(w, M.PATH, { format = 1, lang = chosen or 'auto' }, true) end
end

function M.load()
  local r = rawget(_G, 'jsonReadFile')
  if not r then return end
  local ok, d = pcall(r, M.PATH)
  if ok and type(d) == 'table' then chosen = isCode(d.lang) and d.lang or nil end
end

-- The text of a key in the language in use ({name} placeholders from `vars`); an unknown key comes back as it is
function M.t(key, vars)
  local pack = PACKS[M.lang()]
  local s = (pack and pack[key]) or PACKS.en[key] or key
  if vars then
    s = s:gsub('{(%w+)}', function(k)
      local v = vars[k]
      if v == nil then return nil end
      return tostring(v)
    end)
  end
  return s
end

return M
