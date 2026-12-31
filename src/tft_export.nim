## Exportacao de partidas simuladas no mesmo formato JSON do dataset real da Riot.

import std/json
import tft_types

proc toDatasetJson*(res: MatchResult): string =
  var partIds = newJArray()
  var participants = newJArray()

  for i in 0..<NumPlayers:
    let p = res.players[i]
    partIds.add(%p.puuid)

    var unitsArr = newJArray()
    for u in p.units:
      var itemsArr = newJArray()
      for k in 0..<u.compCount:
        itemsArr.add(%ComponentCatalog[u.components[k]])
      let def = UnitCatalog[u.unitId]
      unitsArr.add(%*{
        "character_id": def.characterId,
        "itemNames": itemsArr,
        "name": "",
        "rarity": def.cost - 1,
        "tier": u.star
      })

    var traitsArr = newJArray()
    for t in p.traits:
      traitsArr.add(%*{
        "name": t.name,
        "num_units": t.numUnits,
        "style": t.style,
        "tier_current": t.tierCurrent,
        "tier_total": t.tierTotal
      })

    participants.add(%*{
      "companion": {
        "content_ID": "sim-default",
        "item_ID": 1,
        "skin_ID": 0,
        "species": ""
      },
      "gold_left": p.goldLeft,
      "last_round": p.lastRound,
      "level": p.level,
      "missions": {"PlayerScore2": p.placement},
      "placement": p.placement,
      "players_eliminated": p.playersEliminated,
      "puuid": p.puuid,
      "riotIdGameName": "SimAgent" & $(p.id + 1),
      "riotIdTagline": "SIM",
      "time_eliminated": p.timeEliminated,
      "total_damage_to_players": p.totalDamageToPlayers,
      "units": unitsArr,
      "traits": traitsArr
    })

  let root = %*{
    "match_id": res.matchId,
    "elo_semente": "simulado",
    "coletado_em": "simulado",
    "dados": {
      "metadata": {
        "data_version": "6",
        "match_id": res.matchId,
        "participants": partIds
      },
      "info": {
        "endOfGameResult": "GameComplete",
        "gameCreation": 0,
        "gameId": res.seed,
        "game_datetime": 0,
        "matchId": res.matchId,
        "game_length": res.gameLength,
        "game_version": "TFT-Sim-Nim-v1",
        "mapId": 22,
        "participants": participants
      }
    }
  }
  $root
