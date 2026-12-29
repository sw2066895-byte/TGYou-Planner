import Foundation
// 合成区间，仅验证时间算法。
func item(_ s: Int, _ e: Int) -> PlanEntry {
    PlanEntry(day:"A",title:"测试",kind:.work,start:s,end:e)
}
let a = item(480,600), b = item(540,720), c = item(720,740)
precondition(!a.conflicts(a) && a.conflicts(b) && !b.conflicts(c))
precondition(PlanMath.total([b,c,a]) == 260)
precondition(PlanMath.gaps([c,b,a]) == [420..<480,740..<1380])
precondition(PlanMath.gaps([a,b,c],from:700) == [740..<1380])
precondition(PlanMath.total([item(0,500),item(1300,1440)]) == 160)
precondition(PlanMath.gaps([],from:1400).isEmpty)
precondition(PlanMath.gaps([item(0,1440)]).isEmpty)
precondition(PlanMath.suggestions(for:item(490,550),among:[a,b,c],from:420) == [420,740])
precondition(PlanMath.suggestions(for:a,among:[a],from:420) == [480])
let data = try JSONEncoder().encode(a)
let restored = try JSONDecoder().decode(PlanEntry.self,from:data)
precondition(restored == a)
print("通过时间轴算法与存储检查")
