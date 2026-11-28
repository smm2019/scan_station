// ㉖v295 推送调度三规则 纯逻辑验证（dart run 直跑，脱 App/脱服务器）
// 规则来源：11-28 E-09-29 撞格案回放——保存后30秒防抖=账本黑洞；1秒即时档须能抢占旧长防抖；
// 在途单飞防基线交错；补推只认"在途期间真有新请求"（用pending判会无限循环）。
import '../lib/ledger_push_sched.dart';

int _fail = 0, _total = 0;
void ck(String name, bool cond, [Object? info]) {
  _total++;
  if (!cond) _fail++;
  print('${cond ? 'PASS' : 'FAIL!'} [$name]${info != null ? '  [$info]' : ''}');
}

void main() {
  // ① 档位抢占
  ck('无定时器→排期', pushShouldPreempt(null, 1));
  ck('无定时器→长档也排', pushShouldPreempt(null, 15));
  ck('★1秒即时档抢占旧30秒防抖（保存即推不被压住）', pushShouldPreempt(30, 1));
  ck('★1秒即时档抢占旧15秒防抖', pushShouldPreempt(15, 1));
  ck('2秒档不抢占（阈值>2才算长防抖）', !pushShouldPreempt(2, 1));
  ck('长档15秒遇1秒在队不重置（连扫合并语义保留）', !pushShouldPreempt(1, 15));
  ck('长档30秒遇1秒在队不重置', !pushShouldPreempt(1, 30));
  ck('同档15秒遇15秒不重置（v127节流不重置）', !pushShouldPreempt(15, 15));
  ck('同档1秒遇1秒不重置（连扫合并）', !pushShouldPreempt(1, 1));
  // ② 在途单飞
  ck('★在途→阻塞新发起（单飞防基线交错）', pushInflightBlocks(true));
  ck('空闲→放行', !pushInflightBlocks(false));
  // ③ 补推判定
  ck('★在途有新请求+本轮成功→补推一轮', pushShouldFollowUp(true, 0));
  ck('★无新请求不补推（防每轮无限补推循环）', !pushShouldFollowUp(false, 0));
  ck('★本轮失败不叠推（已排30秒重试）', !pushShouldFollowUp(true, 1));
  ck('失败+无新请求不补', !pushShouldFollowUp(false, 2));
  print('\n===== v295 推送调度三规则：${_total - _fail}/$_total PASS =====');
  if (_fail > 0) throw StateError('调度规则破防');
}
