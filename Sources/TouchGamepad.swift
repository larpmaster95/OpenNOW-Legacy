import UIKit

private final class PadButton: UIView {
    var change: ((Bool)->Void)?
    private let label = UILabel()
    private var held = false
    init(_ title: String) {
        super.init(frame:.zero); backgroundColor = UIColor(white:0.12,alpha:0.62)
        layer.borderColor = UIColor(white:1,alpha:0.55).cgColor; layer.borderWidth = 1
        label.text = title; label.textColor = .white; label.font = .boldSystemFont(ofSize:15); label.textAlignment = .center; label.adjustsFontSizeToFitWidth = true; label.isUserInteractionEnabled = false; addSubview(label)
        isAccessibilityElement = true; accessibilityLabel = title; accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() { super.layoutSubviews(); label.frame = bounds.insetBy(dx:3,dy:2); layer.cornerRadius = min(bounds.width,bounds.height)/2 }
    private func set(_ value:Bool) { guard held != value else { return }; held = value; backgroundColor = value ? UIColor(white:1,alpha:0.44) : UIColor(white:0.12,alpha:0.62); change?(value) }
    func reset() { set(false) }
    override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent?) { set(true) }
    override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent?) { set(false) }
    override func touchesCancelled(_ touches:Set<UITouch>,with event:UIEvent?) { set(false) }
}
private final class PadStick: UIView {
    var change: ((Int16,Int16)->Void)?
    private let knob = UIView(); private var delta = CGPoint.zero
    override init(frame:CGRect) { super.init(frame:frame); backgroundColor = UIColor(white:0.1,alpha:0.48); layer.borderColor = UIColor(white:1,alpha:0.55).cgColor; layer.borderWidth = 1; knob.backgroundColor = UIColor(white:1,alpha:0.4); knob.isUserInteractionEnabled = false; addSubview(knob) }
    required init?(coder:NSCoder) { fatalError() }
    override func layoutSubviews() { super.layoutSubviews(); layer.cornerRadius = bounds.width/2; let d = bounds.width*0.42; knob.bounds = CGRect(x:0,y:0,width:d,height:d); knob.layer.cornerRadius=d/2; knob.center=CGPoint(x:bounds.midX+delta.x,y:bounds.midY+delta.y) }
    private func move(_ touch:UITouch) { let p=touch.location(in:self); let radius=max(1,bounds.width*0.36); let x=(p.x-bounds.midX)/radius, y=(p.y-bounds.midY)/radius; let length=max(1,hypot(x,y)); delta=CGPoint(x:x/length*radius,y:y/length*radius); setNeedsLayout(); change?(LegacyPadState.axis(Double(x/length)),LegacyPadState.axis(Double(-y/length))) }
    func reset() { delta = .zero; setNeedsLayout(); change?(0,0) }
    override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent?) { if let t=touches.first { move(t) } }
    override func touchesMoved(_ touches:Set<UITouch>,with event:UIEvent?) { if let t=touches.first { move(t) } }
    override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent?) { reset() }
    override func touchesCancelled(_ touches:Set<UITouch>,with event:UIEvent?) { reset() }
}
final class TouchGamepad: UIView {
    private var state = LegacyPadState()
    var onChange: ((LegacyPadState)->Void)?
    private var buttons = [String:PadButton]()
    private let left = PadStick(frame:.zero), right = PadStick(frame:.zero)
    override init(frame:CGRect) {
        super.init(frame:frame); isMultipleTouchEnabled = true
        for (name,mask) in [("↑",0x0001),("↓",0x0002),("←",0x0004),("→",0x0008),("Start",0x0010),("Back",0x0020),("L3",0x0040),("R3",0x0080),("LB",0x0100),("RB",0x0200),("A",0x1000),("B",0x2000),("X",0x4000),("Y",0x8000)] {
            let b=PadButton(name); b.change = { [weak self] held in guard let self=self else{return}; let bit=UInt16(mask); if held {self.state.buttons |= bit} else {self.state.buttons &= ~bit}; self.emit() }; buttons[name]=b; addSubview(b)
        }
        for name in ["LT","RT"] { let b=PadButton(name); b.change = { [weak self] held in guard let self=self else{return}; if name == "LT" {self.state.lt=held ? 255:0} else {self.state.rt=held ? 255:0}; self.emit() }; buttons[name]=b; addSubview(b) }
        addSubview(left); addSubview(right)
        left.change = { [weak self] x,y in self?.state.lx=x; self?.state.ly=y; self?.emit() }
        right.change = { [weak self] x,y in self?.state.rx=x; self?.state.ry=y; self?.emit() }
    }
    required init?(coder:NSCoder) { fatalError() }
    private func emit() { onChange?(state) }
    func reset() { buttons.values.forEach{$0.reset()}; left.reset(); right.reset(); state=LegacyPadState(); emit() }
    override func hitTest(_ point:CGPoint,with event:UIEvent?) -> UIView? { let hit=super.hitTest(point,with:event); return hit === self ? nil : hit }
    override func layoutSubviews() {
        super.layoutSubviews(); let w=bounds.width,h=bounds.height; let s=min(55,max(27,min(w/13,h/6.5))); let d=s*2.1; let inset=s*0.25
        func place(_ n:String,_ x:CGFloat,_ y:CGFloat,_ width:CGFloat?=nil) { buttons[n]?.frame=CGRect(x:x,y:y,width:width ?? s,height:s*0.86) }
        let bottom=h-inset-s, rightEdge=w-inset-s
        left.frame=CGRect(x:inset,y:bottom-d,width:d,height:d); right.frame=CGRect(x:w-inset-d,y:bottom-d,width:d,height:d)
        let lx=inset+s, rx=w-inset-2*s, y=max(inset+s*1.9,bottom-d-s*1.9)
        place("↑",lx,y-s*0.8); place("↓",lx,y+s*0.8); place("←",lx-s,y); place("→",lx+s,y)
        place("Y",rx,y-s*0.8); place("A",rx,y+s*0.8); place("X",rx-s,y); place("B",rx+s,y)
        place("LT",inset,inset); place("LB",inset+s*1.1,inset); place("RT",rightEdge,inset); place("RB",rightEdge-s*1.1,inset)
        place("L3",inset,bottom); place("R3",rightEdge,bottom); place("Back",w/2-s*1.5,bottom,s*1.4); place("Start",w/2+s*0.1,bottom,s*1.4)
    }
}
