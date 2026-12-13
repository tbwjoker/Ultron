import SwiftUI

struct AssistantMark:View {
    var body:some View {
        Canvas { c, size in
            c.scaleBy(x:size.width/100,y:size.height/100)
            let ink=Color.primary
            c.fill(Path(ellipseIn:CGRect(x:19,y:19,width:62,height:62)),with:.color(Color(red:1,green:0.47,blue:0.28)))
            var wave=Path()
            wave.move(to:.init(x:6,y:57))
            wave.addCurve(to:.init(x:56,y:41),control1:.init(x:20,y:73),control2:.init(x:39,y:28))
            wave.addCurve(to:.init(x:94,y:43),control1:.init(x:69,y:53),control2:.init(x:81,y:68))
            c.stroke(wave,with:.color(ink),style:.init(lineWidth:7,lineCap:.round))
        }.accessibilityHidden(true)
    }
}
