-- AutoStation: menu shown by KamiHub.
return {
    title = { en = "Stations", pt = "Estações" },
    description = { en = "Production speed of the stations (AutoStation keeps them fed).",
                    pt = "Velocidade das estações de produção (o AutoStation mantém elas abastecidas)." },
    order = 40,
    config = "config.ini",
    items = {
        { key = "Speed", type = "choice", default = "1",
          label = { en = "Station speed", pt = "Velocidade das estações" },
          note = { en = "Smelter, refinery, kiln, cooking station, drying rack and the others. Instant: about half a second per item.",
                   pt = "Fundição, refinaria, forno, estação de cozinha, varal e as outras. Instantâneo: meio segundo por item." },
          options = {
              { v = "1", en = "Game", pt = "Jogo" },
              { v = "2", en = "x2", pt = "x2" }, { v = "3", en = "x3", pt = "x3" },
              { v = "5", en = "x5", pt = "x5" }, { v = "10", en = "x10", pt = "x10" },
              { v = "instant", en = "Instant", pt = "Instantâneo" },
          } },
        { key = "Queue", type = "choice", default = "1",
          label = { en = "Queue slots", pt = "Espaços na fila" },
          note = { en = "Crafting stations only (not planters or hatcheries). Applies the next time the world loads.", pt = "Só estações de fabricar (não canteiros nem chocadeiras). Vale na próxima vez que o mundo carregar." },
          options = {
              { v = "1", en = "Game", pt = "Jogo" },
              { v = "2", en = "x2", pt = "x2" }, { v = "3", en = "x3", pt = "x3" }, { v = "5", en = "x5", pt = "x5" },
          } },
        { type = "text", label = { en = "Ctrl+F5: start/stop feeding the nearest station", pt = "Ctrl+F5: abastecer ou parar a estação mais perto" } },
    },
}
