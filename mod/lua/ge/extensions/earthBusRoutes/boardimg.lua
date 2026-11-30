-- The pictures of the stop boards (plan 015): a dot-matrix font, a small palette canvas, the electronic departure board and the paper
-- timetable drawn into it, and a PNG writer (8-bit RGB, stored deflate blocks). Pure Lua with no game calls, so the tests run it
-- under lupa and the game (LuaJIT) runs the same code. The game cannot draw text into a texture and a web view is only for vehicle
-- screens (docs/new/015), so the board's face is made here and written as a file that a Material shows.
--
-- Everything is drawn in capitals: the 5x7 font has Latin, Cyrillic and Greek letters, and the accents are put over or under the
-- letter (2 rows above, 2 below), so Czech, Polish, Turkish, Ukrainian, Greek and the other European names read. A letter the font
-- does not have (CJK, Arabic) is drawn as a question mark.
local M = {}
local unpack = table.unpack or unpack

-- ---- the font ------------------------------------------------------------------------------------------------------------------

M.GLYPH_W, M.GLYPH_H, M.ADVANCE = 5, 7, 6      -- columns and rows of a glyph, and the step to the next one
M.ABOVE, M.BELOW = 2, 2                         -- rows for accents over and under a glyph
M.CELL_ROWS = M.ABOVE + M.GLYPH_H + M.BELOW     -- 11: the height of a line of text in glyph rows
M.SPACE_ADV = 4                                 -- a space is narrower

-- 7 rows of 5 columns, "/" between the rows
local G = {
  A = '.###./#...#/#...#/#####/#...#/#...#/#...#', B = '####./#...#/#...#/####./#...#/#...#/####.',
  C = '.###./#...#/#..../#..../#..../#...#/.###.', D = '###../#..#./#...#/#...#/#...#/#..#./###..',
  E = '#####/#..../#..../####./#..../#..../#####', F = '#####/#..../#..../####./#..../#..../#....',
  G = '.###./#...#/#..../#.###/#...#/#...#/.####', H = '#...#/#...#/#...#/#####/#...#/#...#/#...#',
  I = '.###./..#../..#../..#../..#../..#../.###.', J = '..###/...#./...#./...#./...#./#..#./.##..',
  K = '#...#/#..#./#.#../##.../#.#../#..#./#...#', L = '#..../#..../#..../#..../#..../#..../#####',
  M = '#...#/##.##/#.#.#/#.#.#/#...#/#...#/#...#', N = '#...#/#...#/##..#/#.#.#/#..##/#...#/#...#',
  O = '.###./#...#/#...#/#...#/#...#/#...#/.###.', P = '####./#...#/#...#/####./#..../#..../#....',
  Q = '.###./#...#/#...#/#...#/#.#.#/#..#./.##.#', R = '####./#...#/#...#/####./#.#../#..#./#...#',
  S = '.####/#..../#..../.###./....#/....#/####.', T = '#####/..#../..#../..#../..#../..#../..#..',
  U = '#...#/#...#/#...#/#...#/#...#/#...#/.###.', V = '#...#/#...#/#...#/#...#/#...#/.#.#./..#..',
  W = '#...#/#...#/#...#/#.#.#/#.#.#/##.##/#...#', X = '#...#/#...#/.#.#./..#../.#.#./#...#/#...#',
  Y = '#...#/#...#/.#.#./..#../..#../..#../..#..', Z = '#####/....#/...#./..#../.#.../#..../#####',
  ['0'] = '.###./#...#/#..##/#.#.#/##..#/#...#/.###.', ['1'] = '..#../.##../..#../..#../..#../..#../.###.',
  ['2'] = '.###./#...#/....#/...#./..#../.#.../#####', ['3'] = '####./....#/....#/.###./....#/....#/####.',
  ['4'] = '...#./..##./.#.#./#..#./#####/...#./...#.', ['5'] = '#####/#..../####./....#/....#/#...#/.###.',
  ['6'] = '..##./.#.../#..../####./#...#/#...#/.###.', ['7'] = '#####/....#/...#./..#../.#.../.#.../.#...',
  ['8'] = '.###./#...#/#...#/.###./#...#/#...#/.###.', ['9'] = '.###./#...#/#...#/.####/....#/...#./.##..',
  ['.'] = '...../...../...../...../...../.##../.##..', [','] = '...../...../...../...../.##../..#../.#...',
  [':'] = '...../.##../.##../...../.##../.##../.....', [';'] = '...../.##../.##../...../.##../..#../.#...',
  ['-'] = '...../...../...../#####/...../...../.....', ['+'] = '...../..#../..#../#####/..#../..#../.....',
  ['/'] = '....#/....#/...#./..#../.#.../#..../#....', ['('] = '...#./..#../.#.../.#.../.#.../..#../...#.',
  [')'] = '.#.../..#../...#./...#./...#./..#../.#...', ["'"] = '..#../..#../.#.../...../...../...../.....',
  ['"'] = '.#.#./.#.#./.#.#./...../...../...../.....', ['&'] = '.##../#..#./#.#../.#.../#.#.#/#..#./.##.#',
  ['!'] = '..#../..#../..#../..#../..#../...../..#..', ['?'] = '.###./#...#/....#/...#./..#../...../..#..',
  ['%'] = '##..#/##..#/...#./..#../.#.../#..##/#..##', ['>'] = '#..../.#.../..#../...#./..#../.#.../#....',
  ['<'] = '....#/...#./..#../.#.../..#../...#./....#', ['='] = '...../...../#####/...../#####/...../.....',
  ['*'] = '...../#.#.#/.###./#####/.###./#.#.#/.....', ['_'] = '...../...../...../...../...../...../#####',
  ['#'] = '.#.#./.#.#./#####/.#.#./#####/.#.#./.#.#.',
  -- Cyrillic letters that do not look like a Latin one
  BE = '#####/#..../#..../####./#...#/#...#/####.', GHE = '#####/#..../#..../#..../#..../#..../#....',
  DE = '..##./.#.#./#..#./#..#./#..#./#####/#...#', ZHE = '#.#.#/#.#.#/.###./..#../.###./#.#.#/#.#.#',
  II = '#...#/#...#/#..##/#.#.#/##..#/#...#/#...#', EL = '..###/.#..#/.#..#/.#..#/.#..#/#...#/#...#',
  PE = '#####/#...#/#...#/#...#/#...#/#...#/#...#', EF = '..#../.###./#.#.#/#.#.#/.###./..#../..#..',
  TSE = '#..#./#..#./#..#./#..#./#..#./#####/....#', CHE = '#...#/#...#/#...#/.####/....#/....#/....#',
  SHA = '#.#.#/#.#.#/#.#.#/#.#.#/#.#.#/#.#.#/#####', SHCHA = '#.#.#/#.#.#/#.#.#/#.#.#/#.#.#/#####/....#',
  HARD = '##.../.#.../.#.../.###./.#..#/.#..#/.###.', YERU = '#...#/#...#/#...#/###.#/#..##/#..##/###.#',
  SOFT = '#..../#..../#..../####./#...#/#...#/####.', EREV = '####./....#/....#/.####/....#/....#/####.',
  YU = '#..#./#.#.#/#.#.#/###.#/#.#.#/#.#.#/#..#.', YA = '.####/#...#/#...#/.####/.#.#./#..#./#...#',
  UKE = '.###./#...#/#..../###../#..../#...#/.###.', GHEU = '....#/#####/#..../#..../#..../#..../#....',
  U_CYR = '#...#/#...#/#...#/.####/....#/....#/.###.', ZE = '####./....#/....#/.###./....#/....#/####.',
  -- Greek letters that do not look like a Latin one
  DELTA = '..#../..#../.#.#./.#.#./#...#/#...#/#####', THETA = '.###./#...#/#...#/#####/#...#/#...#/.###.',
  LAMBDA = '..#../..#../.#.#./.#.#./#...#/#...#/#...#', XI = '#####/...../.###./...../...../...../#####',
  SIGMA = '#####/#..../.#.../..#../.#.../#..../#####', PSI = '#.#.#/#.#.#/#.#.#/.###./..#../..#../..#..',
  OMEGA = '.###./#...#/#...#/#...#/.#.#./.#.#./##.##',
  -- letters with a stroke
  LSTROKE = '#..../#..../#.#../##.../#..../#..../#####', DSTROKE = '###../#..#./#...#/####./#...#/#..#./###..',
  OSTROKE = '.###./#..##/#.#.#/#.#.#/##..#/#...#/.###.', QMARK = '.###./#...#/....#/...#./..#../...../..#..',
  BOX = '#####/#...#/#...#/#...#/#...#/#...#/#####',
}

-- accents: 2 rows over the glyph (or under it)
local MARKS = {
  acute = { above = { '...#.', '..#..' } }, grave = { above = { '.#...', '..#..' } },
  circ = { above = { '..#..', '.#.#.' } }, tilde = { above = { '.##.#', '#.##.' } },
  diaer = { above = { '.#.#.', '.....' } }, ring = { above = { '.###.', '.#.#.' } },
  caron = { above = { '.#.#.', '..#..' } }, breve = { above = { '#...#', '.###.' } },
  macron = { above = { '.###.', '.....' } }, dot = { above = { '..#..', '.....' } },
  dacute = { above = { '..#.#', '.#.#.' } },
  cedilla = { below = { '..#..', '..##.' } }, comma = { below = { '..#..', '.#...' } },
  ogonek = { below = { '....#', '...#.' } },
}

-- Letters made of a glyph and an accent: [base glyph key] = { accent = 'the letters, capitals and small, in UTF-8' }
local COMPOSED = {
  A = { grave = 'Àà', acute = 'Áá', circ = 'Ââ', tilde = 'Ãã', diaer = 'Ää', ring = 'Åå', breve = 'Ăă', macron = 'Āā', ogonek = 'Ąą' },
  C = { acute = 'Ćć', circ = 'Ĉĉ', dot = 'Ċċ', caron = 'Čč', cedilla = 'Çç' },
  D = { caron = 'Ďď' },
  E = { grave = 'Èè', acute = 'Éé', circ = 'Êê', diaer = 'Ëë', macron = 'Ēē', breve = 'Ĕĕ', dot = 'Ėė', ogonek = 'Ęę', caron = 'Ěě' },
  G = { circ = 'Ĝĝ', breve = 'Ğğ', dot = 'Ġġ', cedilla = 'Ģģ' },
  H = { circ = 'Ĥĥ' },
  I = { grave = 'Ìì', acute = 'Íí', circ = 'Îî', diaer = 'Ïï', tilde = 'Ĩĩ', macron = 'Īī', breve = 'Ĭĭ', ogonek = 'Įį', dot = 'İ' },
  J = { circ = 'Ĵĵ' },
  K = { cedilla = 'Ķķ' },
  L = { acute = 'Ĺĺ', cedilla = 'Ļļ', caron = 'Ľľ' },
  N = { acute = 'Ńń', tilde = 'Ññ', cedilla = 'Ņņ', caron = 'Ňň' },
  O = { grave = 'Òò', acute = 'Óó', circ = 'Ôô', tilde = 'Õõ', diaer = 'Öö', macron = 'Ōō', breve = 'Ŏŏ', dacute = 'Őő' },
  R = { acute = 'Ŕŕ', cedilla = 'Ŗŗ', caron = 'Řř' },
  S = { acute = 'Śś', circ = 'Ŝŝ', cedilla = 'Şş', caron = 'Šš', comma = 'Șș' },
  T = { cedilla = 'Ţţ', caron = 'Ťť', comma = 'Țț' },
  U = { grave = 'Ùù', acute = 'Úú', circ = 'Ûû', tilde = 'Ũũ', diaer = 'Üü', macron = 'Ūū', breve = 'Ŭŭ', ring = 'Ůů', dacute = 'Űű', ogonek = 'Ųų' },
  W = { circ = 'Ŵŵ' },
  Y = { acute = 'Ýý', circ = 'Ŷŷ', diaer = 'Ÿÿ' },
  Z = { acute = 'Źź', dot = 'Żż', caron = 'Žž' },
  II = { breve = 'Йй' },                                       -- Cyrillic И
}
-- whole letters that are another glyph
local DIRECT = {
  ['Ł'] = 'LSTROKE', ['ł'] = 'LSTROKE', ['Đ'] = 'DSTROKE', ['đ'] = 'DSTROKE', ['Ð'] = 'DSTROKE', ['ð'] = 'DSTROKE',
  ['Ø'] = 'OSTROKE', ['ø'] = 'OSTROKE', ['Ħ'] = 'H', ['ħ'] = 'H', ['ı'] = 'I', ['Ŧ'] = 'T', ['ŧ'] = 'T',
  -- Cyrillic
  ['А'] = 'A', ['а'] = 'A', ['Б'] = 'BE', ['б'] = 'BE', ['В'] = 'B', ['в'] = 'B', ['Г'] = 'GHE', ['г'] = 'GHE', ['Д'] = 'DE', ['д'] = 'DE',
  ['Е'] = 'E', ['е'] = 'E', ['Ж'] = 'ZHE', ['ж'] = 'ZHE', ['З'] = 'ZE', ['з'] = 'ZE', ['И'] = 'II', ['и'] = 'II', ['К'] = 'K', ['к'] = 'K',
  ['Л'] = 'EL', ['л'] = 'EL', ['М'] = 'M', ['м'] = 'M', ['Н'] = 'H', ['н'] = 'H', ['О'] = 'O', ['о'] = 'O', ['П'] = 'PE', ['п'] = 'PE',
  ['Р'] = 'P', ['р'] = 'P', ['С'] = 'C', ['с'] = 'C', ['Т'] = 'T', ['т'] = 'T', ['У'] = 'U_CYR', ['у'] = 'U_CYR', ['Ф'] = 'EF', ['ф'] = 'EF',
  ['Х'] = 'X', ['х'] = 'X', ['Ц'] = 'TSE', ['ц'] = 'TSE', ['Ч'] = 'CHE', ['ч'] = 'CHE', ['Ш'] = 'SHA', ['ш'] = 'SHA', ['Щ'] = 'SHCHA',
  ['щ'] = 'SHCHA', ['Ъ'] = 'HARD', ['ъ'] = 'HARD', ['Ы'] = 'YERU', ['ы'] = 'YERU', ['Ь'] = 'SOFT', ['ь'] = 'SOFT', ['Э'] = 'EREV',
  ['э'] = 'EREV', ['Ю'] = 'YU', ['ю'] = 'YU', ['Я'] = 'YA', ['я'] = 'YA', ['І'] = 'I', ['і'] = 'I', ['Є'] = 'UKE', ['є'] = 'UKE',
  ['Ґ'] = 'GHEU', ['ґ'] = 'GHEU', ['Ј'] = 'J', ['ј'] = 'J', ['Љ'] = 'EL', ['љ'] = 'EL', ['Њ'] = 'H', ['њ'] = 'H',
  -- Greek
  ['Α'] = 'A', ['α'] = 'A', ['Β'] = 'B', ['β'] = 'B', ['Γ'] = 'GHE', ['γ'] = 'GHE', ['Δ'] = 'DELTA', ['δ'] = 'DELTA', ['Ε'] = 'E', ['ε'] = 'E',
  ['Ζ'] = 'Z', ['ζ'] = 'Z', ['Η'] = 'H', ['η'] = 'H', ['Θ'] = 'THETA', ['θ'] = 'THETA', ['Ι'] = 'I', ['ι'] = 'I', ['Κ'] = 'K', ['κ'] = 'K',
  ['Λ'] = 'LAMBDA', ['λ'] = 'LAMBDA', ['Μ'] = 'M', ['μ'] = 'M', ['Ν'] = 'N', ['ν'] = 'N', ['Ξ'] = 'XI', ['ξ'] = 'XI', ['Ο'] = 'O', ['ο'] = 'O',
  ['Π'] = 'PE', ['π'] = 'PE', ['Ρ'] = 'P', ['ρ'] = 'P', ['Σ'] = 'SIGMA', ['σ'] = 'SIGMA', ['ς'] = 'SIGMA', ['Τ'] = 'T', ['τ'] = 'T',
  ['Υ'] = 'Y', ['υ'] = 'Y', ['Φ'] = 'EF', ['φ'] = 'EF', ['Χ'] = 'X', ['χ'] = 'X', ['Ψ'] = 'PSI', ['ψ'] = 'PSI', ['Ω'] = 'OMEGA', ['ω'] = 'OMEGA',
  -- punctuation of other typefaces
  ['‐'] = '-', ['‑'] = '-', ['‒'] = '-', ['–'] = '-', ['—'] = '-', ['−'] = '-', ['‘'] = "'", ['’'] = "'", ['‚'] = ',', ['′'] = "'",
  ['“'] = '"', ['”'] = '"', ['„'] = '"', ['″'] = '"', ['«'] = '"', ['»'] = '"', ['·'] = '.', ['•'] = '.', ['…'] = '.', [' '] = ' ',
}
-- letters that become two glyphs
local PAIR = { ['ß'] = 'SS', ['Æ'] = 'AE', ['æ'] = 'AE', ['Œ'] = 'OE', ['œ'] = 'OE', ['Þ'] = 'TH', ['þ'] = 'TH', ['№'] = 'N.' }
-- Cyrillic and Greek letters that carry an accent
local ACCENTED = {
  ['Й'] = { 'II', 'breve' }, ['й'] = { 'II', 'breve' }, ['Ё'] = { 'E', 'diaer' }, ['ё'] = { 'E', 'diaer' }, ['Ї'] = { 'I', 'diaer' }, ['ї'] = { 'I', 'diaer' },
  ['Ά'] = { 'A', 'acute' }, ['ά'] = { 'A', 'acute' }, ['Έ'] = { 'E', 'acute' }, ['έ'] = { 'E', 'acute' }, ['Ή'] = { 'H', 'acute' }, ['ή'] = { 'H', 'acute' },
  ['Ί'] = { 'I', 'acute' }, ['ί'] = { 'I', 'acute' }, ['Ό'] = { 'O', 'acute' }, ['ό'] = { 'O', 'acute' }, ['Ύ'] = { 'Y', 'acute' }, ['ύ'] = { 'Y', 'acute' },
  ['Ώ'] = { 'OMEGA', 'acute' }, ['ώ'] = { 'OMEGA', 'acute' }, ['ϊ'] = { 'I', 'diaer' }, ['ΐ'] = { 'I', 'diaer' }, ['ϋ'] = { 'Y', 'diaer' },
}

local function parseGlyph(s)
  local rows = {}
  for r in (s .. '/'):gmatch('([^/]*)/') do rows[#rows + 1] = r end
  return rows
end

local GLYPHS = {}
for k, v in pairs(G) do GLYPHS[k] = parseGlyph(v) end
for _, m in pairs(MARKS) do
  if m.above then m.pattern, m.y0 = parseGlyph(m.above[1] .. '/' .. m.above[2]), -M.ABOVE end
  if m.below then m.pattern, m.y0 = parseGlyph(m.below[1] .. '/' .. m.below[2]), M.GLYPH_H end
end

-- every character of a UTF-8 string, as a table of strings (a broken byte stays a one-byte string)
local function chars(s)
  local out = {}
  local i, n = 1, #s
  while i <= n do
    local b = s:byte(i)
    local len = 1
    if b >= 240 then len = 4 elseif b >= 224 then len = 3 elseif b >= 192 then len = 2 end
    out[#out + 1] = s:sub(i, i + len - 1)
    i = i + len
  end
  return out
end
M.chars = chars

-- character -> { glyph key, accent name | nil }, built once from the tables above
local RESOLVED = {}
for base, byAccent in pairs(COMPOSED) do
  for accent, letters in pairs(byAccent) do
    for _, ch in ipairs(chars(letters)) do RESOLVED[ch] = { base, accent } end
  end
end
for ch, g in pairs(DIRECT) do RESOLVED[ch] = { g } end
for ch, v in pairs(ACCENTED) do RESOLVED[ch] = v end

-- the glyph(s) of a character: a list of { key, accent }. Capitals for small letters, a pair for a ligature, a box for the unknown.
function M.resolve(ch)
  if #ch == 1 then
    local up = ch:upper()
    if GLYPHS[up] then return { { up } } end
    if ch == ' ' or ch == '\t' then return { { ' ' } } end
    return { { 'QMARK' } }
  end
  local r = RESOLVED[ch]
  if r then return { r } end
  local p = PAIR[ch]
  if p then
    local out = {}
    for c in p:gmatch('.') do out[#out + 1] = { c } end
    return out
  end
  return { { 'QMARK' } }
end

-- can the font draw every character of the text (a letter it knows, or a space)?
function M.canDraw(text)
  for _, ch in ipairs(chars(text)) do
    if ch ~= ' ' then
      local g = M.resolve(ch)
      if g[1][1] == 'QMARK' and ch ~= '?' then return false end
    end
  end
  return true
end

-- width of the text in pixels at the scale
function M.textWidth(text, scale)
  local w = 0
  for _, ch in ipairs(chars(text)) do
    for _, g in ipairs(M.resolve(ch)) do w = w + (g[1] == ' ' and M.SPACE_ADV or M.ADVANCE) * scale end
  end
  return w
end

-- the text cut to the width (pixels), a full stop in place of what does not fit
function M.fit(text, scale, maxW)
  if M.textWidth(text, scale) <= maxW then return text end
  local cs = chars(text)
  while #cs > 1 do
    cs[#cs] = nil
    local t = table.concat(cs):gsub('%s+$', '') .. '.'
    if M.textWidth(t, scale) <= maxW then return t end
  end
  return cs[1] or ''
end

-- ---- the canvas ------------------------------------------------------------------------------------------------------------------

local Canvas = {}
Canvas.__index = Canvas

-- palette = { {r, g, b} ... } (at most 256, index 0 is the first); bg = the index of the background
function M.newCanvas(w, h, palette, bg)
  return setmetatable({ w = w, h = h, pal = palette, bg = bg or 0, rows = {} }, Canvas)
end

local function rowOf(self, y)
  local r = self.rows[y]
  if not r then
    r = {}
    local bg = self.bg
    for x = 1, self.w do r[x] = bg end
    self.rows[y] = r
  end
  return r
end

-- fill a rectangle (x, y from the top left, 0-based; clipped to the canvas)
function Canvas:rect(x, y, w, h, c)
  local x0, y0 = math.max(0, math.floor(x)), math.max(0, math.floor(y))
  local x1, y1 = math.min(self.w, math.floor(x + w)), math.min(self.h, math.floor(y + h))
  for yy = y0 + 1, y1 do
    local r = rowOf(self, yy)
    for xx = x0 + 1, x1 do r[xx] = c end
  end
end

function Canvas:pixel(x, y, c)
  if x < 0 or y < 0 or x >= self.w or y >= self.h then return end
  rowOf(self, y + 1)[x + 1] = c
end

-- one glyph with its top left at (x, y); `dot` = the lit square is this much smaller than the step (the look of an LED)
function Canvas:glyph(key, accent, x, y, scale, c, dot)
  local rows = GLYPHS[key]
  if not rows then return end
  local sz = math.max(1, scale - (dot or 0))
  for ry = 1, M.GLYPH_H do
    local line = rows[ry]
    for rx = 1, M.GLYPH_W do
      if line:sub(rx, rx) == '#' then self:rect(x + (rx - 1) * scale, y + (ry - 1) * scale, sz, sz, c) end
    end
  end
  local m = accent and MARKS[accent]
  if m then
    local pat, y0 = m.pattern, m.y0
    for ry = 1, 2 do
      local line = pat[ry]
      for rx = 1, M.GLYPH_W do
        if line:sub(rx, rx) == '#' then self:rect(x + (rx - 1) * scale, y + (y0 + ry - 1) * scale, sz, sz, c) end
      end
    end
  end
end

-- text with the top of its capitals at y; returns the x after it
function Canvas:text(x, y, text, scale, c, dot)
  for _, ch in ipairs(chars(text)) do
    for _, g in ipairs(M.resolve(ch)) do
      if g[1] == ' ' then x = x + M.SPACE_ADV * scale
      else
        self:glyph(g[1], g[2], x, y, scale, c, dot)
        x = x + M.ADVANCE * scale
      end
    end
  end
  return x
end

-- text with its right end at x
function Canvas:textRight(x, y, text, scale, c, dot)
  self:text(x - M.textWidth(text, scale), y, text, scale, c, dot)
end

-- ---- PNG -------------------------------------------------------------------------------------------------------------------------

-- 32-bit xor / and / shift: LuaJIT's bit library in the game, the native operators of Lua 5.3+ in the tests
local bxor, band, rshift
do
  local bit = rawget(_G, 'bit')
  if not bit then local ok, b = pcall(require, 'bit') if ok then bit = b end end
  if bit then
    bxor, band, rshift = bit.bxor, bit.band, bit.rshift
  else
    local f = load('return function(a, b) return a ~ b end, function(a, b) return a & b end, function(a, n) return a >> n end')
    bxor, band, rshift = f()
  end
end

local CRC = {}
for n = 0, 255 do
  local c = n
  for _ = 1, 8 do
    if band(c, 1) == 1 then c = bxor(0xEDB88320, rshift(c, 1)) else c = rshift(c, 1) end
  end
  CRC[n] = c
end

local byte = string.byte
local function crcUpdate(crc, s)
  for i = 1, #s do crc = bxor(CRC[band(bxor(crc, byte(s, i)), 255)], rshift(crc, 8)) end
  return crc
end

local function u32(n) return n % 4294967296 end
local function be32(n)
  n = u32(n)
  return string.char(math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256)
end

-- crc of the pieces, as an unsigned number
local function crcOf(...)
  local crc = 0xFFFFFFFF
  for _, s in ipairs({ ... }) do crc = crcUpdate(crc, s) end
  return u32(bxor(crc, 0xFFFFFFFF))
end
M.crc32 = function(s) return crcOf(s) end

local function chunk(kind, data) return be32(#data) .. kind .. data .. be32(crcOf(kind, data)) end

local function adler(s, a, b)
  for i = 1, #s do
    a = a + byte(s, i)
    if a >= 65521 then a = a - 65521 end
    b = b + a
    if b >= 65521 then b = b - 65521 end
  end
  return a, b
end

-- a zlib stream of stored (uncompressed) blocks: a texture on disk costs little to write and nothing to unpack
local function zlibStored(raw)
  local out = { '\120\1' }
  local n = #raw
  local pos = 1
  while pos <= n or pos == 1 do
    local len = math.min(65535, n - pos + 1)
    local final = (pos + len > n) and 1 or 0
    out[#out + 1] = string.char(final, len % 256, math.floor(len / 256), (65535 - len) % 256, math.floor((65535 - len) / 256))
    out[#out + 1] = raw:sub(pos, pos + len - 1)
    pos = pos + len
    if final == 1 then break end
  end
  return out
end

-- rows: function(y) -> the row's w palette indexes as a string (y = 1 .. h). Written as 8-bit RGB: every loader reads it (a palette
-- PNG is not certain to load as a texture in the game), and the expansion is one string.gsub a row, in C.
function M.encodePng(w, h, palette, rows)
  local map = {}
  for i, c in ipairs(palette) do map[string.char(i - 1)] = string.char(c[1], c[2], c[3]) end
  local raw = {}
  for y = 1, h do raw[#raw + 1] = '\0' .. (rows(y):gsub('.', map)) end
  local data = table.concat(raw)
  local a, b = adler(data, 1, 0)
  local z = zlibStored(data)
  z[#z + 1] = be32(b * 65536 + a)
  local ihdr = be32(w) .. be32(h) .. string.char(8, 2, 0, 0, 0)
  return table.concat({ '\137PNG\r\n\26\n', chunk('IHDR', ihdr), chunk('IDAT', table.concat(z)), chunk('IEND', '') })
end

-- the canvas as PNG bytes
function Canvas:png()
  local bgRow = string.char(self.bg):rep(self.w)
  local rows = self.rows
  local w = self.w
  return M.encodePng(self.w, self.h, self.pal, function(y)
    local r = rows[y]
    if not r then return bgRow end
    local parts = {}
    for i = 1, w, 512 do parts[#parts + 1] = string.char(unpack(r, i, math.min(w, i + 511))) end
    return table.concat(parts)
  end)
end

-- ---- colours ---------------------------------------------------------------------------------------------------------------------

local function hexColour(s)
  s = tostring(s or '')
  local r, g, b = s:match('^#(%x%x)(%x%x)(%x%x)$')
  if r then return { tonumber(r, 16), tonumber(g, 16), tonumber(b, 16) } end
  return { 136, 136, 136 }
end

-- black or white text on this colour
local function inkOn(c)
  return (0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3]) > 150
end

-- a palette that grows by the line colours; returns the index of a colour (the base one when 250 are used up)
local function addColour(pal, c)
  for i, p in ipairs(pal) do if p[1] == c[1] and p[2] == c[2] and p[3] == c[3] then return i - 1 end end
  if #pal >= 250 then return 1 end
  pal[#pal + 1] = c
  return #pal - 1
end

-- ---- the electronic board --------------------------------------------------------------------------------------------------------

M.BOARD_W, M.BOARD_H = 640, 384
M.BOARD_SCALE = 3                  -- a lit dot is 2 x 2 pixels in a step of 3
local BOARD_PAL = { { 6, 6, 8 }, { 255, 170, 0 }, { 105, 64, 0 }, { 255, 70, 50 }, { 80, 230, 110 }, { 235, 235, 235 } }
local BK, AMBER, DIM, RED, GREEN, WHITE = 0, 1, 2, 3, 4, 5

-- model from boards.boardModel: { name, clock, caps = { title, line, to, plat, min, now, none }, rows = { { time, ref, colour, dest,
-- plat, rel, late } }, hasPlat }. Returns the PNG bytes, width, height.
function M.renderBoard(model)
  local pal = {}
  for i, c in ipairs(BOARD_PAL) do pal[i] = c end
  local cv = M.newCanvas(M.BOARD_W, M.BOARD_H, pal, BK)
  local s = M.BOARD_SCALE
  local W = M.BOARD_W
  local pad = 12
  local caps = model.caps or {}
  -- header: the station on the left, the clock on the right, a rule under them
  local clockW = M.textWidth(model.clock or '', s)
  cv:text(pad, 8 + M.ABOVE * s, M.fit(tostring(model.name or ''), s, W - 2 * pad - clockW - 3 * s), s, AMBER, 1)
  cv:textRight(W - pad, 8 + M.ABOVE * s, model.clock or '', s, WHITE, 1)
  cv:rect(pad, 52, W - 2 * pad, 2, DIM)
  -- the column heads, small and dim
  local cs = 2
  local cols = M.boardColumns(s, W - 2 * pad, model.hasPlat)
  local ty = 58 + M.ABOVE * cs
  cv:text(pad + cols.time, ty, caps.dep or '', cs, DIM, 0)
  cv:text(pad + cols.ref, ty, caps.line or '', cs, DIM, 0)
  cv:text(pad + cols.dest, ty, caps.to or '', cs, DIM, 0)
  if model.hasPlat then cv:text(pad + cols.plat, ty, caps.plat or '', cs, DIM, 0) end
  cv:textRight(W - pad, ty, caps['min'] or '', cs, DIM, 0)
  -- the departures
  local y0 = 76
  local pitch = 38
  if #(model.rows or {}) == 0 then
    cv:text(pad, y0 + M.ABOVE * s + pitch, M.fit(caps.none or '', s, W - 2 * pad), s, AMBER, 1)
  end
  for i, r in ipairs(model.rows or {}) do
    local y = y0 + (i - 1) * pitch + M.ABOVE * s
    cv:text(pad + cols.time, y, r.time or '', s, r.late and r.late ~= '' and DIM + 1 or AMBER, 1)
    -- the line's colour: a swatch before its number
    local sw = addColour(pal, hexColour(r.colour))
    cv:rect(pad + cols.ref, y, 2 * s, M.GLYPH_H * s, sw)
    cv:text(pad + cols.ref + 3 * s, y, M.fit(tostring(r.ref or ''), s, cols.dest - cols.ref - 3 * s - s), s, AMBER, 1)
    local late = r.late and r.late ~= '' and r.late or nil
    local lateW = late and (M.textWidth(late, s) + s) or 0
    cv:text(pad + cols.dest, y, M.fit(tostring(r.dest or ''), s, cols.destW - lateW), s, AMBER, 1)
    if late then cv:text(pad + cols.dest + math.min(M.textWidth(M.fit(tostring(r.dest or ''), s, cols.destW - lateW), s) + s, cols.destW - lateW + s), y, late, s, RED, 1) end
    if model.hasPlat and r.plat and r.plat ~= '' then cv:text(pad + cols.plat, y, M.fit(r.plat, s, cols.platW), s, AMBER, 1) end
    local rel = r.rel or ''
    cv:textRight(W - pad, y, rel, s, (r.now and GREEN) or AMBER, 1)
  end
  return cv:png(), M.BOARD_W, M.BOARD_H
end

-- the x of each column of the board (pixels from the left margin) and the widths of the ones that are cut
function M.boardColumns(s, width, hasPlat)
  local adv = M.ADVANCE * s
  local c = { time = 0, ref = 6 * adv }
  c.dest = c.ref + 5 * adv
  local relW = 7 * adv
  local platW = hasPlat and 4 * adv or 0
  c.plat = width - relW - platW
  c.platW = platW - adv
  c.destW = (hasPlat and c.plat or (width - relW)) - c.dest - adv
  return c
end

-- ---- the paper timetable ---------------------------------------------------------------------------------------------------------

M.PAPER_W, M.PAPER_H = 512, 768
local PAPER_PAL = { { 247, 244, 232 }, { 20, 20, 24 }, { 120, 120, 120 }, { 24, 52, 108 }, { 255, 255, 255 }, { 226, 223, 210 } }
local PAPER, INK, GREY, HEAD, WHITEP, STRIPE = 0, 1, 2, 3, 4, 5
M.PAPER_HEAD_H = 92
M.PAPER_MARGIN = 10

-- the size of one block (a line's table) at a scale and a column width: rows of hours, minutes wrapped to the width
local function blockSize(b, s, colW)
  local hourW = (2 * M.ADVANCE + 3) * s
  local entryW = 3 * M.ADVANCE * s
  local perRow = math.max(1, math.floor((colW - hourW) / entryW))
  local rows = 0
  for _, hr in ipairs(b.hours) do rows = rows + math.ceil(#hr.m / perRow) end
  local head = (M.GLYPH_H + 3) * s + 4
  return head + rows * 10 * s + 6, perRow, hourW, entryW, rows
end

-- Where the blocks go: { scale, cols, colW, placed = { { block, x, y, h } }, left = n blocks that did not fit }
function M.layoutPaper(blocks)
  local W, H = M.PAPER_W, M.PAPER_H
  local m = M.PAPER_MARGIN
  local top, bottom = M.PAPER_HEAD_H + 8, H - m - 2
  local region = bottom - top
  local best
  for _, cfg in ipairs({ { 3, 1 }, { 2, 1 }, { 2, 2 }, { 1, 1 }, { 1, 2 } }) do
    local s, ncols = cfg[1], cfg[2]
    local colW = math.floor((W - 2 * m - (ncols - 1) * 12) / ncols)
    local placed, col, y, fit = {}, 1, 0, 0
    for _, b in ipairs(blocks) do
      local h = blockSize(b, s, colW)
      if y + h > region and y > 0 then col = col + 1 y = 0 end
      if col > ncols or h > region then break end
      placed[#placed + 1] = { block = b, x = m + (col - 1) * (colW + 12), y = top + y, h = h }
      y = y + h + 6
      fit = fit + 1
    end
    best = { scale = s, cols = ncols, colW = colW, placed = placed, left = #blocks - fit }
    if fit == #blocks then return best end
  end
  return best
end

-- model from boards.paperModel: { name, caps = { tt, dayLabel }, blocks = { { ref, colour, dest, hours = { { h, m = { minutes } } } } }, more }
-- Returns the PNG bytes, width, height.
function M.renderPaper(model)
  local pal = {}
  for i, c in ipairs(PAPER_PAL) do pal[i] = c end
  local W, H = M.PAPER_W, M.PAPER_H
  local cv = M.newCanvas(W, H, pal, PAPER)
  local m = M.PAPER_MARGIN
  local caps = model.caps or {}
  -- the head: the stop's name, then what this is and which days
  cv:rect(0, 0, W, M.PAPER_HEAD_H, HEAD)
  local name = tostring(model.name or '')
  local ns = M.textWidth(name, 3) <= W - 2 * m and 3 or 2
  cv:text(m, 8 + M.ABOVE * ns, M.fit(name, ns, W - 2 * m), ns, WHITEP, 0)
  local sub = tostring(caps.tt or '') .. '  ' .. tostring(caps.dayLabel or '')
  cv:text(m, 8 + (M.CELL_ROWS + 1) * ns + M.ABOVE * 2, M.fit(sub, 2, W - 2 * m), 2, WHITEP, 0)
  cv:rect(0, M.PAPER_HEAD_H, W, 3, INK)
  local lay = M.layoutPaper(model.blocks or {})
  local s = lay.scale
  for _, p in ipairs(lay.placed) do
    local b = p.block
    local _, perRow, hourW, entryW = blockSize(b, s, lay.colW)
    local x, y = p.x, p.y
    -- the line's chip and where it goes
    local chip = addColour(pal, hexColour(b.colour))
    local ink = inkOn(pal[chip + 1]) and INK or WHITEP
    local refW = M.textWidth(tostring(b.ref or ''), s) + 4 * s
    local headH = (M.GLYPH_H + 3) * s
    cv:rect(x, y, refW, headH, chip)
    cv:text(x + 2 * s, y + (headH - M.GLYPH_H * s) / 2, tostring(b.ref or ''), s, ink, 0)
    cv:text(x + refW + 2 * s, y + (headH - M.GLYPH_H * s) / 2, M.fit(tostring(b.dest or ''), s, lay.colW - refW - 2 * s), s, INK, 0)
    cv:rect(x, y + headH + 2, lay.colW, 1, INK)
    -- the hours, each with its minutes
    local ry = y + headH + 4
    local stripe = false
    for _, hr in ipairs(b.hours) do
      local k = 1
      while k <= #hr.m do
        if stripe then cv:rect(x, ry - s, lay.colW, 10 * s, STRIPE) end
        if k == 1 then cv:text(x + s, ry, ('%02d'):format(hr.h), s, INK, 0) end
        cv:rect(x + hourW - 2 * s, ry - s, 1, 10 * s, GREY)
        for j = 0, perRow - 1 do
          local mm = hr.m[k + j]
          if not mm then break end
          cv:text(x + hourW + j * entryW, ry, ('%02d'):format(mm), s, INK, 0)
        end
        k = k + perRow
        ry = ry + 10 * s
        stripe = not stripe
      end
    end
  end
  if (model.more or 0) + lay.left > 0 then
    local more = '+' .. tostring((model.more or 0) + lay.left)
    cv:textRight(W - m, H - m - M.GLYPH_H * 2 - 2, more, 2, GREY, 0)
  end
  return cv:png(), W, H
end

return M
