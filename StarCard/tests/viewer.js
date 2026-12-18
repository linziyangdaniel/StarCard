// Source contracts and translated geometry checks. No UIKit runtime is emulated.
const fs=require("fs"), assert=require("node:assert/strict");
const read=n=>fs.readFileSync("StarCard.swiftpm/"+n+".swift","utf8");
const ui=read("StarCardApp"), view=read("Viewer"), page=read("PhotoPage"), paging=read("Paging"), session=read("Session");
for (const [name,event] of [["done","exitViewer"],["previousButton","goBack"],["nextButton","goForward"]]) {
  assert.ok(view.split("\n").some(l=>l.includes("install("+name+",") && l.includes("#selector("+event+")")));
}
assert.ok(view.indexOf("view.addSubview(pager)") < view.indexOf("view.addSubview(item)"));
assert.ok(view.includes("material.isUserInteractionEnabled = false"));
assert.ok(ui.includes("close: { preview = nil }") && view.includes("close()"));
assert.ok(view.includes("pager.isPagingEnabled = true") && view.includes("pager.setContentOffset(target, animated: animate)"));
assert.ok(!view.includes("DragGesture") && page.includes("UITapGestureRecognizer"));
assert.ok(view.includes("case UIKeyCommand.inputLeftArrow: keyboardStep(-1, from: .command)"));
assert.ok(view.includes("case UIKeyCommand.inputRightArrow: keyboardStep(1, from: .command)"));
assert.ok(view.includes("case UIKeyCommand.inputEscape: exitViewer()"));
assert.ok(view.includes('\"0\",\"1\",\"2\",\"3\",\"4\",\"5\"'));
assert.ok(view.includes("model.rateInViewer(f.id, score)") && session.includes("ratingQueue.append((id,value))"));
assert.ok(ui.includes('Label("一键同步星级", systemImage: "arrow.up.arrow.down")'));
assert.ok(ui.indexOf("mergeButton.labelStyle")<ui.indexOf("ToolbarSpacer") && ui.indexOf("ToolbarSpacer")<ui.indexOf("syncButton.labelStyle") && ui.indexOf("syncButton.labelStyle")<ui.indexOf("ruleMenu.labelStyle"));
assert.equal((ui.match(/Picker\("同步规则"/g)||[]).length,1);
assert.ok(!ui.includes('Button("同步当前结果")'));
assert.ok(paging.includes("min(CGFloat(count-1),max(0,(offset / width).rounded()))"));
let samples=0;
for(const [W,H] of [[320,580],[390,844],[568,320],[640,480],[744,1133],[1024,768],[1194,834],[1366,1024],[834,1194]]) {
  for(const topSafe of [0,24,38]) for(const bottomSafe of [0,21,34]) {
    const width=W-32,left=16,right=W-16,mid=W/2,top=Math.max(48,topSafe+24);
    for(const paired of [false,true]) for(const status of [false,true]) {
      const reserve=paired?192:112, stacked=width-2*reserve<174 && H>420, small=width-2*reserve<174&&!stacked;
      const tw=stacked?Math.min(width,300):small?Math.max(0,width-reserve-58):Math.min(370,width-2*reserve);
      const nameX=small?left+58:mid-tw/2;
      assert.ok(top>=topSafe+24 && left+48<right-180);
      if(!stacked) {assert.ok(nameX>=left+48);assert.ok(nameX+tw<=right-(paired?180:100));}
      assert.ok(top+(stacked?104:48)<H-Math.max(28,bottomSafe+14)-(status?110:82));
      for(const n of [1,2,5,340]) {
        const nearest=off=>Math.min(n-1,Math.max(0,Math.round(off/W)));
        assert.equal(nearest(-W*.2),0);assert.equal(nearest(n*W),n-1);
        if(n>1) {assert.equal(nearest(.49*W),0); assert.equal(nearest(.51*W),1);}
      }
      ++samples;
    }
  }
}
console.log("Viewer source checks passed; "+samples+" safe-area and control-layout model cases");

assert.match(view,/!UIAccessibility\.isReduceMotionEnabled\s*&&/);
assert.doesNotMatch(view,/UIAccessibility\.isReduceMotion\b/);
console.log("Reduce Motion property spelling verified");
const buttons=read("ArrowButtons");
assert(view.includes("pager.allowsKeyboardScrolling = false") && page.includes("allowsKeyboardScrolling = false"));
for (const [key,step] of [["Left",-1],["Right",1]]) {
  assert(view.includes("case .keyboard"+key+"Arrow: keyboardStep("+step+", from: .press)"));
  assert(buttons.includes("(."+key.toLowerCase()+"Arrow,"+step+")"));
}
assert(view.includes("case UIKeyCommand.inputLeftArrow: keyboardStep(-1, from: .command)"));
assert(view.includes("case UIKeyCommand.inputRightArrow: keyboardStep(1, from: .command)"));
assert(view.includes("keyboardStep(delta, from: .hardware)"));
assert(view.includes("if delta < 0 { goBack() } else { goForward() }"));
assert(view.includes("arrowButtons.detach()") && view.includes("UIScene.didActivateNotification"));
assert(buttons.includes("button.pressedChangedHandler = nil"));
const expression = paging.match(/if (interval < [^\n{]+) \{ return false/)[1];
const reject = Function("interval","source","last","return "+expression);
function simulate(events){
  let page = 2, last;
  for (let [time, source, direction] of events) {
    if(last && last.direction===direction && reject(time-last.time,source,last)) continue;
    last={time,source,direction};
    page=Math.min(4,Math.max(0,page+direction));
  }
  return page;
}
const routes=["hardware","command","press"];
let checks=0;
for(const d of [-1,1]) for(const x of routes) for(const y of routes) for(const z of routes){
  assert.equal(simulate([[0,x,d],[.006,y,d],[.014,z,d]]),2+d);
  assert.equal(simulate([[0,x,d],[.010,y,d],[.14,z,d]]),2+d*2);
  assert.equal(simulate([[0,x,d],[.012,y,d],[.040,z,-d]]),2);
  checks+=3;
}
console.log(checks+" translated gate/route model checks passed (no iPad event delivery tested)");

// Keep local input independent of the foreground-only global button callback.
const local=view.slice(view.indexOf("private var acceptsKeys:"),view.indexOf("private var ownsHardwareInput:"));
assert(local.includes("presentedViewController == nil"));
assert(!local.includes("isKeyWindow") && !local.includes("foregroundActive"));
assert(view.includes("window.isKeyWindow && window.windowScene?.activationState == .foregroundActive"));
assert(view.includes("guard let self, self.ownsHardwareInput else { return }"));
assert(view.includes("view = PhotoSurface()") && view.includes("view.becomeFirstResponder()"));
assert(view.includes("titlePlate.isHidden = !chrome && cue.isEmpty"));
assert(view.includes("titlePlate.isHidden = !self.chrome"));
assert(view.includes("guard !closed, presentedViewController == nil else { return nil }"));
assert.doesNotMatch(view+ui,/testKeyboard|testingKeyboard|keyboardButton|keyWidth|外接键盘测试|键盘图标/);
assert(view.includes("name.frame = CGRect(x: 10,y: 4,width: max(0,tw-20)"));
assert(view.includes("count.frame = CGRect(x: 4,y: 25,width: max(0,tw-8)"));
for(const [letter,dir] of [["a",-1],["d",1]]) {
  assert(view.includes('case "'+letter+'": keyboardStep('+dir+', from: .command)'));
  assert(view.includes('case .keyboard'+letter.toUpperCase()+': keyboardStep('+dir+', from: .press)'));
}
console.log("Keyboard focus, centered title and alternate key source contracts passed");
