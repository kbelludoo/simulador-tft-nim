## Atributos reais das unidades do Set 19 (gerado por treino/baixar_atributos_patch.nim).
## NAO edite manualmente; regenere ao atualizar dados/atributos_set_real.json.

import tft_types

type
  UnitStats* = object
    cost*: int
    hp*: float32
    damage*: float32
    armor*: float32
    magicResist*: float32
    attackSpeed*: float32
    range*: float32
    maxMana*: float32

const UnitStatsCatalog*: array[NumUnits, UnitStats] = [
  UnitStats(cost: 1, hp: 700.0'f32, damage: 50.0'f32, armor: 40.0'f32, magicResist: 40.0'f32, attackSpeed: 0.6000'f32, range: 1.0'f32, maxMana: 120.0'f32), # 0: DA_Elise19
  UnitStats(cost: 1, hp: 500.0'f32, damage: 40.0'f32, armor: 25.0'f32, magicResist: 25.0'f32, attackSpeed: 0.7000'f32, range: 4.0'f32, maxMana: 3.0'f32), # 1: DA_Gnar19
  UnitStats(cost: 1, hp: 650.0'f32, damage: 30.0'f32, armor: 35.0'f32, magicResist: 35.0'f32, attackSpeed: 0.7500'f32, range: 1.0'f32, maxMana: 40.0'f32), # 2: DA_Katarina19
  UnitStats(cost: 1, hp: 650.0'f32, damage: 42.0'f32, armor: 35.0'f32, magicResist: 35.0'f32, attackSpeed: 0.7500'f32, range: 1.0'f32, maxMana: 30.0'f32), # 3: DA_Kayn19
  UnitStats(cost: 1, hp: 700.0'f32, damage: 45.0'f32, armor: 45.0'f32, magicResist: 45.0'f32, attackSpeed: 0.6500'f32, range: 1.0'f32, maxMana: 0.0'f32), # 4: DA_Kennen19
  UnitStats(cost: 1, hp: 700.0'f32, damage: 65.0'f32, armor: 40.0'f32, magicResist: 40.0'f32, attackSpeed: 0.6000'f32, range: 1.0'f32, maxMana: 90.0'f32), # 5: DA_Kobuko19
  UnitStats(cost: 1, hp: 700.0'f32, damage: 45.0'f32, armor: 40.0'f32, magicResist: 40.0'f32, attackSpeed: 0.6000'f32, range: 1.0'f32, maxMana: 100.0'f32), # 6: DA_Lillia19
  UnitStats(cost: 1, hp: 500.0'f32, damage: 30.0'f32, armor: 25.0'f32, magicResist: 25.0'f32, attackSpeed: 0.7000'f32, range: 4.0'f32, maxMana: 40.0'f32), # 7: DA_Neeko19
  UnitStats(cost: 1, hp: 650.0'f32, damage: 60.0'f32, armor: 40.0'f32, magicResist: 40.0'f32, attackSpeed: 0.6000'f32, range: 1.0'f32, maxMana: 0.0'f32), # 8: DA_Olaf19
  UnitStats(cost: 1, hp: 700.0'f32, damage: 45.0'f32, armor: 30.0'f32, magicResist: 30.0'f32, attackSpeed: 0.6000'f32, range: 1.0'f32, maxMana: 90.0'f32), # 9: DA_Sett19
  UnitStats(cost: 1, hp: 700.0'f32, damage: 65.0'f32, armor: 40.0'f32, magicResist: 40.0'f32, attackSpeed: 0.6500'f32, range: 1.0'f32, maxMana: 90.0'f32), # 10: DA_Taric19
  UnitStats(cost: 1, hp: 500.0'f32, damage: 35.0'f32, armor: 25.0'f32, magicResist: 25.0'f32, attackSpeed: 0.7000'f32, range: 4.0'f32, maxMana: 65.0'f32), # 11: DA_Varus19
  UnitStats(cost: 1, hp: 500.0'f32, damage: 50.0'f32, armor: 25.0'f32, magicResist: 25.0'f32, attackSpeed: 0.7000'f32, range: 4.0'f32, maxMana: 80.0'f32), # 12: DA_Yunara19
  UnitStats(cost: 1, hp: 500.0'f32, damage: 10.0'f32, armor: 25.0'f32, magicResist: 25.0'f32, attackSpeed: 0.7000'f32, range: 4.0'f32, maxMana: 50.0'f32), # 13: DA_Ziggs19
  UnitStats(cost: 1, hp: 500.0'f32, damage: 30.0'f32, armor: 25.0'f32, magicResist: 25.0'f32, attackSpeed: 0.7000'f32, range: 4.0'f32, maxMana: 90.0'f32), # 14: DA_Zoe19
  UnitStats(cost: 2, hp: 900.0'f32, damage: 50.0'f32, armor: 45.0'f32, magicResist: 45.0'f32, attackSpeed: 0.6000'f32, range: 1.0'f32, maxMana: 80.0'f32), # 15: DA_Annie19
  UnitStats(cost: 2, hp: 550.0'f32, damage: 50.0'f32, armor: 30.0'f32, magicResist: 30.0'f32, attackSpeed: 0.7500'f32, range: 5.0'f32, maxMana: 60.0'f32), # 16: DA_Ashe19
  UnitStats(cost: 2, hp: 750.0'f32, damage: 45.0'f32, armor: 45.0'f32, magicResist: 45.0'f32, attackSpeed: 0.8000'f32, range: 1.0'f32, maxMana: 40.0'f32), # 17: DA_Camille19
  UnitStats(cost: 2, hp: 550.0'f32, damage: 40.0'f32, armor: 30.0'f32, magicResist: 30.0'f32, attackSpeed: 0.7500'f32, range: 4.0'f32, maxMana: 35.0'f32), # 18: DA_Ezreal19
  UnitStats(cost: 2, hp: 950.0'f32, damage: 50.0'f32, armor: 45.0'f32, magicResist: 45.0'f32, attackSpeed: 0.5500'f32, range: 1.0'f32, maxMana: 80.0'f32), # 19: DA_Gragas19
  UnitStats(cost: 2, hp: 950.0'f32, damage: 50.0'f32, armor: 45.0'f32, magicResist: 45.0'f32, attackSpeed: 0.6500'f32, range: 1.0'f32, maxMana: 90.0'f32), # 20: DA_Illaoi19
  UnitStats(cost: 2, hp: 750.0'f32, damage: 15.0'f32, armor: 50.0'f32, magicResist: 50.0'f32, attackSpeed: 0.7500'f32, range: 1.0'f32, maxMana: 30.0'f32), # 21: DA_Jax19
  UnitStats(cost: 2, hp: 550.0'f32, damage: 30.0'f32, armor: 30.0'f32, magicResist: 30.0'f32, attackSpeed: 0.7500'f32, range: 4.0'f32, maxMana: 50.0'f32), # 22: DA_Karthus19
  UnitStats(cost: 2, hp: 550.0'f32, damage: 30.0'f32, armor: 30.0'f32, magicResist: 30.0'f32, attackSpeed: 0.7500'f32, range: 4.0'f32, maxMana: 20.0'f32), # 23: DA_Lucian19
  UnitStats(cost: 2, hp: 550.0'f32, damage: 35.0'f32, armor: 30.0'f32, magicResist: 30.0'f32, attackSpeed: 0.7500'f32, range: 4.0'f32, maxMana: 40.0'f32), # 24: DA_Lulu19
  UnitStats(cost: 2, hp: 550.0'f32, damage: 30.0'f32, armor: 30.0'f32, magicResist: 30.0'f32, attackSpeed: 0.7500'f32, range: 4.0'f32, maxMana: 40.0'f32), # 25: DA_Lux19
  UnitStats(cost: 2, hp: 950.0'f32, damage: 50.0'f32, armor: 45.0'f32, magicResist: 45.0'f32, attackSpeed: 0.6000'f32, range: 1.0'f32, maxMana: 75.0'f32), # 26: DA_Nasus19
  UnitStats(cost: 2, hp: 750.0'f32, damage: 45.0'f32, armor: 40.0'f32, magicResist: 40.0'f32, attackSpeed: 0.8000'f32, range: 1.0'f32, maxMana: 40.0'f32), # 27: DA_Qiyana19
  UnitStats(cost: 2, hp: 550.0'f32, damage: 30.0'f32, armor: 30.0'f32, magicResist: 30.0'f32, attackSpeed: 0.7500'f32, range: 4.0'f32, maxMana: 45.0'f32), # 28: DA_RenataGlasc19
  UnitStats(cost: 2, hp: 950.0'f32, damage: 50.0'f32, armor: 40.0'f32, magicResist: 40.0'f32, attackSpeed: 0.6500'f32, range: 1.0'f32, maxMana: 110.0'f32), # 29: DA_Renekton19
  UnitStats(cost: 2, hp: 550.0'f32, damage: 42.0'f32, armor: 30.0'f32, magicResist: 30.0'f32, attackSpeed: 0.7500'f32, range: 4.0'f32, maxMana: 55.0'f32), # 30: DA_Samira19
  UnitStats(cost: 2, hp: 700.0'f32, damage: 30.0'f32, armor: 30.0'f32, magicResist: 30.0'f32, attackSpeed: 0.7500'f32, range: 4.0'f32, maxMana: 50.0'f32), # 31: DA_Seraphine19_Indie
  UnitStats(cost: 2, hp: 550.0'f32, damage: 45.0'f32, armor: 30.0'f32, magicResist: 30.0'f32, attackSpeed: 0.7500'f32, range: 4.0'f32, maxMana: 55.0'f32), # 32: DA_Tristana19
  UnitStats(cost: 3, hp: 1200.0'f32, damage: 50.0'f32, armor: 60.0'f32, magicResist: 60.0'f32, attackSpeed: 0.6500'f32, range: 1.0'f32, maxMana: 120.0'f32), # 33: DA_Amumu19
  UnitStats(cost: 3, hp: 650.0'f32, damage: 30.0'f32, armor: 35.0'f32, magicResist: 35.0'f32, attackSpeed: 0.7500'f32, range: 4.0'f32, maxMana: 80.0'f32), # 34: DA_Bard19
  UnitStats(cost: 3, hp: 1100.0'f32, damage: 55.0'f32, armor: 50.0'f32, magicResist: 50.0'f32, attackSpeed: 0.6000'f32, range: 1.0'f32, maxMana: 135.0'f32), # 35: DA_Braum19
  UnitStats(cost: 3, hp: 850.0'f32, damage: 50.0'f32, armor: 45.0'f32, magicResist: 45.0'f32, attackSpeed: 0.8000'f32, range: 1.0'f32, maxMana: 30.0'f32), # 36: DA_Briar19
  UnitStats(cost: 3, hp: 650.0'f32, damage: 45.0'f32, armor: 35.0'f32, magicResist: 35.0'f32, attackSpeed: 0.7500'f32, range: 4.0'f32, maxMana: 60.0'f32), # 37: DA_Draven19
  UnitStats(cost: 3, hp: 1100.0'f32, damage: 50.0'f32, armor: 50.0'f32, magicResist: 50.0'f32, attackSpeed: 0.6500'f32, range: 1.0'f32, maxMana: 120.0'f32), # 38: DA_Ekko19
  UnitStats(cost: 3, hp: 850.0'f32, damage: 30.0'f32, armor: 50.0'f32, magicResist: 50.0'f32, attackSpeed: 0.8000'f32, range: 1.0'f32, maxMana: 40.0'f32), # 39: DA_Evelynn19
  UnitStats(cost: 3, hp: 1100.0'f32, damage: 50.0'f32, armor: 50.0'f32, magicResist: 50.0'f32, attackSpeed: 0.6500'f32, range: 1.0'f32, maxMana: 120.0'f32), # 40: DA_Galio19
  UnitStats(cost: 3, hp: 1100.0'f32, damage: 50.0'f32, armor: 50.0'f32, magicResist: 50.0'f32, attackSpeed: 0.6500'f32, range: 1.0'f32, maxMana: 140.0'f32), # 41: DA_KSante19
  UnitStats(cost: 3, hp: 650.0'f32, damage: 30.0'f32, armor: 35.0'f32, magicResist: 35.0'f32, attackSpeed: 0.7500'f32, range: 5.0'f32, maxMana: 30.0'f32), # 42: DA_Kaisa19
  UnitStats(cost: 3, hp: 800.0'f32, damage: 35.0'f32, armor: 35.0'f32, magicResist: 35.0'f32, attackSpeed: 0.8000'f32, range: 4.0'f32, maxMana: 55.0'f32), # 43: DA_Malzahar19
  UnitStats(cost: 3, hp: 650.0'f32, damage: 55.0'f32, armor: 35.0'f32, magicResist: 35.0'f32, attackSpeed: 0.7500'f32, range: 4.0'f32, maxMana: 20.0'f32), # 44: DA_Senna19
  UnitStats(cost: 3, hp: 1100.0'f32, damage: 40.0'f32, armor: 50.0'f32, magicResist: 50.0'f32, attackSpeed: 0.6000'f32, range: 1.0'f32, maxMana: 120.0'f32), # 45: DA_Swain19
  UnitStats(cost: 3, hp: 650.0'f32, damage: 30.0'f32, armor: 35.0'f32, magicResist: 35.0'f32, attackSpeed: 0.7500'f32, range: 4.0'f32, maxMana: 30.0'f32), # 46: DA_Syndra19
  UnitStats(cost: 3, hp: 800.0'f32, damage: 50.0'f32, armor: 50.0'f32, magicResist: 50.0'f32, attackSpeed: 0.6500'f32, range: 1.0'f32, maxMana: 100.0'f32), # 47: DA_Tibbers19
  UnitStats(cost: 3, hp: 850.0'f32, damage: 55.0'f32, armor: 55.0'f32, magicResist: 55.0'f32, attackSpeed: 0.8000'f32, range: 1.0'f32, maxMana: 40.0'f32), # 48: DA_Viego19
  UnitStats(cost: 4, hp: 850.0'f32, damage: 30.0'f32, armor: 40.0'f32, magicResist: 40.0'f32, attackSpeed: 0.8000'f32, range: 4.0'f32, maxMana: 30.0'f32), # 49: DA_19_Ahri
  UnitStats(cost: 4, hp: 1400.0'f32, damage: 60.0'f32, armor: 60.0'f32, magicResist: 60.0'f32, attackSpeed: 0.6500'f32, range: 1.0'f32, maxMana: 155.0'f32), # 50: DA_Alistar19
  UnitStats(cost: 4, hp: 800.0'f32, damage: 30.0'f32, armor: 40.0'f32, magicResist: 40.0'f32, attackSpeed: 0.7500'f32, range: 4.0'f32, maxMana: 65.0'f32), # 51: DA_Alune19
  UnitStats(cost: 4, hp: 850.0'f32, damage: 35.0'f32, armor: 40.0'f32, magicResist: 40.0'f32, attackSpeed: 0.7500'f32, range: 4.0'f32, maxMana: 60.0'f32), # 52: DA_Aurora19
  UnitStats(cost: 4, hp: 1300.0'f32, damage: 60.0'f32, armor: 70.0'f32, magicResist: 70.0'f32, attackSpeed: 0.6500'f32, range: 1.0'f32, maxMana: 100.0'f32), # 53: DA_Garen19
  UnitStats(cost: 4, hp: 1100.0'f32, damage: 85.0'f32, armor: 60.0'f32, magicResist: 60.0'f32, attackSpeed: 0.6000'f32, range: 2.0'f32, maxMana: 30.0'f32), # 54: DA_Graves19
  UnitStats(cost: 4, hp: 804.0'f32, damage: 30.0'f32, armor: 44.0'f32, magicResist: 44.0'f32, attackSpeed: 0.8400'f32, range: 5.0'f32, maxMana: 4.0'f32), # 55: DA_Jhin19
  UnitStats(cost: 4, hp: 850.0'f32, damage: 55.0'f32, armor: 40.0'f32, magicResist: 40.0'f32, attackSpeed: 0.8000'f32, range: 4.0'f32, maxMana: 90.0'f32), # 56: DA_Jinx19
  UnitStats(cost: 4, hp: 850.0'f32, damage: 10.0'f32, armor: 40.0'f32, magicResist: 40.0'f32, attackSpeed: 0.8000'f32, range: 4.0'f32, maxMana: 50.0'f32), # 57: DA_Kayle19
  UnitStats(cost: 4, hp: 1300.0'f32, damage: 60.0'f32, armor: 60.0'f32, magicResist: 60.0'f32, attackSpeed: 0.6500'f32, range: 1.0'f32, maxMana: 115.0'f32), # 58: DA_Leona19
  UnitStats(cost: 4, hp: 950.0'f32, damage: 10.0'f32, armor: 65.0'f32, magicResist: 65.0'f32, attackSpeed: 0.8500'f32, range: 1.0'f32, maxMana: 25.0'f32), # 59: DA_Locke19
  UnitStats(cost: 4, hp: 850.0'f32, damage: 30.0'f32, armor: 40.0'f32, magicResist: 40.0'f32, attackSpeed: 0.8000'f32, range: 4.0'f32, maxMana: 40.0'f32), # 60: DA_Mel19
  UnitStats(cost: 4, hp: 950.0'f32, damage: 55.0'f32, armor: 60.0'f32, magicResist: 60.0'f32, attackSpeed: 0.6500'f32, range: 1.0'f32, maxMana: 100.0'f32), # 61: DA_Shyvana19
  UnitStats(cost: 4, hp: 1200.0'f32, damage: 50.0'f32, armor: 60.0'f32, magicResist: 60.0'f32, attackSpeed: 0.6000'f32, range: 1.0'f32, maxMana: 100.0'f32), # 62: DA_Thresh19
  UnitStats(cost: 4, hp: 850.0'f32, damage: 62.0'f32, armor: 40.0'f32, magicResist: 40.0'f32, attackSpeed: 0.8000'f32, range: 5.0'f32, maxMana: 50.0'f32), # 63: DA_Vayne19
  UnitStats(cost: 4, hp: 1350.0'f32, damage: 60.0'f32, armor: 65.0'f32, magicResist: 65.0'f32, attackSpeed: 0.6500'f32, range: 1.0'f32, maxMana: 100.0'f32), # 64: DA_Wukong19
  UnitStats(cost: 4, hp: 850.0'f32, damage: 55.0'f32, armor: 40.0'f32, magicResist: 40.0'f32, attackSpeed: 0.8000'f32, range: 4.0'f32, maxMana: 60.0'f32), # 65: DA_Xayah19
  UnitStats(cost: 4, hp: 1100.0'f32, damage: 60.0'f32, armor: 65.0'f32, magicResist: 65.0'f32, attackSpeed: 0.8500'f32, range: 1.0'f32, maxMana: 30.0'f32), # 66: DA_Yasuo19
  UnitStats(cost: 4, hp: 1150.0'f32, damage: 58.0'f32, armor: 70.0'f32, magicResist: 70.0'f32, attackSpeed: 0.8500'f32, range: 1.0'f32, maxMana: 50.0'f32), # 67: DA_Yone19
  UnitStats(cost: 4, hp: 1300.0'f32, damage: 65.0'f32, armor: 60.0'f32, magicResist: 60.0'f32, attackSpeed: 0.6000'f32, range: 1.0'f32, maxMana: 100.0'f32), # 68: DA_Yorick19
  UnitStats(cost: 4, hp: 850.0'f32, damage: 30.0'f32, armor: 40.0'f32, magicResist: 40.0'f32, attackSpeed: 0.8000'f32, range: 4.0'f32, maxMana: 20.0'f32), # 69: DA_Yuumi19
  UnitStats(cost: 4, hp: 1300.0'f32, damage: 65.0'f32, armor: 60.0'f32, magicResist: 60.0'f32, attackSpeed: 0.6000'f32, range: 1.0'f32, maxMana: 110.0'f32), # 70: DA_Zac19
  UnitStats(cost: 5, hp: 1200.0'f32, damage: 60.0'f32, armor: 60.0'f32, magicResist: 60.0'f32, attackSpeed: 0.8500'f32, range: 1.0'f32, maxMana: 45.0'f32), # 71: DA_AkaliKDA19
  UnitStats(cost: 5, hp: 1200.0'f32, damage: 50.0'f32, armor: 65.0'f32, magicResist: 65.0'f32, attackSpeed: 0.9000'f32, range: 1.0'f32, maxMana: 50.0'f32), # 72: DA_Akali_TrueDamage19
  UnitStats(cost: 5, hp: 900.0'f32, damage: 65.0'f32, armor: 45.0'f32, magicResist: 45.0'f32, attackSpeed: 0.8000'f32, range: 5.0'f32, maxMana: 180.0'f32), # 73: DA_Aphelios19
  UnitStats(cost: 5, hp: 2500.0'f32, damage: 140.0'f32, armor: 80.0'f32, magicResist: 80.0'f32, attackSpeed: 0.5500'f32, range: 2.0'f32, maxMana: 120.0'f32), # 74: DA_BaronNashor19
  UnitStats(cost: 5, hp: 1300.0'f32, damage: 80.0'f32, armor: 65.0'f32, magicResist: 65.0'f32, attackSpeed: 0.6000'f32, range: 1.0'f32, maxMana: 80.0'f32), # 75: DA_DrMundo19
  UnitStats(cost: 5, hp: 1200.0'f32, damage: 10.0'f32, armor: 60.0'f32, magicResist: 60.0'f32, attackSpeed: 0.8000'f32, range: 2.0'f32, maxMana: 100.0'f32), # 76: DA_Gwen19
  UnitStats(cost: 5, hp: 900.0'f32, damage: 35.0'f32, armor: 45.0'f32, magicResist: 45.0'f32, attackSpeed: 0.8500'f32, range: 4.0'f32, maxMana: 45.0'f32), # 77: DA_Janna19
  UnitStats(cost: 5, hp: 1300.0'f32, damage: 60.0'f32, armor: 70.0'f32, magicResist: 70.0'f32, attackSpeed: 0.8500'f32, range: 1.0'f32, maxMana: 50.0'f32), # 78: DA_LeeSin19
  UnitStats(cost: 5, hp: 900.0'f32, damage: 85.0'f32, armor: 45.0'f32, magicResist: 45.0'f32, attackSpeed: 0.8500'f32, range: 4.0'f32, maxMana: 50.0'f32), # 79: DA_MissFortune19
  UnitStats(cost: 5, hp: 1250.0'f32, damage: 75.0'f32, armor: 65.0'f32, magicResist: 65.0'f32, attackSpeed: 0.5000'f32, range: 1.0'f32, maxMana: 60.0'f32), # 80: DA_Mordekaiser19
  UnitStats(cost: 5, hp: 1200.0'f32, damage: 50.0'f32, armor: 65.0'f32, magicResist: 65.0'f32, attackSpeed: 0.8000'f32, range: 6.0'f32, maxMana: 45.0'f32), # 81: DA_Nidalee19
  UnitStats(cost: 5, hp: 1200.0'f32, damage: 15.0'f32, armor: 60.0'f32, magicResist: 60.0'f32, attackSpeed: 0.5000'f32, range: 1.0'f32, maxMana: 75.0'f32), # 82: DA_Nunu19
  UnitStats(cost: 5, hp: 1200.0'f32, damage: 70.0'f32, armor: 65.0'f32, magicResist: 65.0'f32, attackSpeed: 0.8500'f32, range: 1.0'f32, maxMana: 30.0'f32), # 83: DA_Pyke19
  UnitStats(cost: 5, hp: 1450.0'f32, damage: 65.0'f32, armor: 80.0'f32, magicResist: 80.0'f32, attackSpeed: 0.9000'f32, range: 2.0'f32, maxMana: 55.0'f32), # 84: DA_Rakan19
  UnitStats(cost: 5, hp: 1400.0'f32, damage: 50.0'f32, armor: 65.0'f32, magicResist: 65.0'f32, attackSpeed: 0.7000'f32, range: 1.0'f32, maxMana: 100.0'f32), # 85: DA_Rell19
  UnitStats(cost: 5, hp: 1300.0'f32, damage: 70.0'f32, armor: 65.0'f32, magicResist: 65.0'f32, attackSpeed: 0.9000'f32, range: 1.0'f32, maxMana: 4.0'f32), # 86: DA_Smeech19
  UnitStats(cost: 5, hp: 1100.0'f32, damage: 0.0'f32, armor: 50.0'f32, magicResist: 50.0'f32, attackSpeed: 0.8000'f32, range: 10.0'f32, maxMana: 240.0'f32), # 87: DA_Sona19
  UnitStats(cost: 5, hp: 950.0'f32, damage: 30.0'f32, armor: 50.0'f32, magicResist: 50.0'f32, attackSpeed: 0.8000'f32, range: 4.0'f32, maxMana: 40.0'f32), # 88: DA_Taliyah19
  UnitStats(cost: 5, hp: 900.0'f32, damage: 55.0'f32, armor: 45.0'f32, magicResist: 45.0'f32, attackSpeed: 0.8000'f32, range: 4.0'f32, maxMana: 100.0'f32), # 89: DA_Teemo19
  UnitStats(cost: 5, hp: 900.0'f32, damage: 30.0'f32, armor: 45.0'f32, magicResist: 45.0'f32, attackSpeed: 0.8000'f32, range: 4.0'f32, maxMana: 50.0'f32), # 90: DA_TwistedFate19
  UnitStats(cost: 5, hp: 1200.0'f32, damage: 80.0'f32, armor: 65.0'f32, magicResist: 65.0'f32, attackSpeed: 0.9000'f32, range: 1.0'f32, maxMana: 50.0'f32), # 91: DA_Vi19
  UnitStats(cost: 5, hp: 1150.0'f32, damage: 40.0'f32, armor: 60.0'f32, magicResist: 60.0'f32, attackSpeed: 0.7500'f32, range: 2.0'f32, maxMana: 40.0'f32), # 92: DA_Vladimir19
  UnitStats(cost: 5, hp: 900.0'f32, damage: 60.0'f32, armor: 45.0'f32, magicResist: 45.0'f32, attackSpeed: 0.8000'f32, range: 4.0'f32, maxMana: 150.0'f32) # 93: DA_Zeri19
]
