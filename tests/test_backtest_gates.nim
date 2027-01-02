## Pure synthetic cache and metric fixtures. No weight paths or real data.
when not defined(backtestTestInclude):
  {.error: "compile with -d:backtestTestInclude".}
import std/[unittest,tempfiles]
include "../treino/backtest_cego.nim"

proc syntheticCache(path:string, ids:seq[string])=
  var f=newFileStream(path,fmWrite)
  defer:f.close()
  f.write("TFTCS1\0\0")
  f.write(0'i32);f.write(ids.len.int32);f.write(0'i32)
  for id in ids:
    f.write(id.len.int32);f.write(id)
    for i in 0..7:
      f.write((i+1).int32);f.write(5'i32);f.write(0'i32);f.write(0'i32);f.write(0'i32)

suite "Blind backtest metric gates":
  test "all tied scores are indeterminate regardless of slot order":
    var left,right:BacktestLobby
    for i in 0..7:
      left.boards[i]=BacktestBoard(placement:i+1,nivel:5)
      right.boards[i]=BacktestBoard(placement:8-i,nivel:5)
    let scores = @[default(array[8,float64])]
    let a=avaliar(scores,scores,@[left])
    let b=avaliar(scores,scores,@[right])
    check a.paresAcerto==0.5 and b.paresAcerto==0.5
    check a.paresMesmoNivel==0.5 and b.paresMesmoNivel==0.5
    check a.nParesEmpatados==28 and b.nParesEmpatados==28
    check a.nParesMesmoNivelEmpatados==28
    check a.maeColocacao==2.625 and b.maeColocacao==2.625
    check a.aucTop4==0.5 and b.aucTop4==0.5

  test "partial tie metrics invariant under joint slot permutation":
    let perm=[7,2,5,0,6,1,4,3]
    var a,b:BacktestLobby
    var x,y:array[8,float64]
    let s:array[8,float64]=[8.0,8.0,6.0,4.0,4.0,4.0,2.0,1.0]
    for i in 0..7:a.boards[i]=BacktestBoard(placement:i+1,nivel:5+i mod 2)
    for i,j in perm:
      b.boards[i]=a.boards[j];x[i]=s[j]
      y[i]=float64(j mod 3)
    var origAux:array[8,float64]
    for i in 0..7: origAux[i]=float64(i mod 3)
    let p=avaliar(@[s],@[origAux],@[a])
    let q=avaliar(@[x],@[y],@[b])
    check p.nParesEmpatados==4 and q.nParesEmpatados==4
    check p.paresAcerto==q.paresAcerto
    check p.paresMesmoNivel==q.paresMesmoNivel
    check abs(p.maeColocacao-q.maeColocacao)<1e-12
    check p.aucTop4==q.aucTop4

  test "missing malformed or repeated match IDs cannot enter the holdout":
    let root=createTempDir("tft-backtest-synthetic-","")
    defer:removeDir(root)
    let oldPath=root/"old.bin"
    let newPath=root/"new.bin"
    syntheticCache(oldPath,@["old"])
    syntheticCache(newPath,@["","  ","new ","new","new","old"])
    let seen=lerMatchIds(oldPath)
    let loaded=carregarNovas(newPath,seen,initTable[string,UnitAttr]())
    check loaded.lobbies.len==1
    check loaded.lobbies[0].matchId=="new"
    check loaded.invalidId==3
    check loaded.overlap==2
    syntheticCache(oldPath,@["old",""])
    expect ValueError:
      discard lerMatchIds(oldPath)

  test "nonfinite scores and shape mismatches cannot produce a blind report":
    var lobby: BacktestLobby
    for i in 0..7:
      lobby.boards[i] = BacktestBoard(placement:i+1,nivel:5)
    let finiteScores = [8.0,7.0,6.0,5.0,4.0,3.0,2.0,1.0]
    for invalid in [NaN, Inf, NegInf]:
      for slot in 0..7:
        var bad = finiteScores
        bad[slot] = invalid
        expect ValueError:
          discard avaliar(@[bad], @[finiteScores], @[lobby])
        expect ValueError:
          discard avaliar(@[finiteScores], @[bad], @[lobby])
    expect ValueError:
      discard avaliar(@[], @[finiteScores], @[lobby])
    expect ValueError:
      discard avaliar(@[finiteScores], @[], @[lobby])
    expect ValueError:
      discard avaliar(@[finiteScores,finiteScores], @[finiteScores], @[lobby])
