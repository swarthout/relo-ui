package com.relo_ui.views

import android.graphics.Color
import android.graphics.Rect
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.view.Choreographer
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import com.relo_ui.core.*
import com.relo_ui.views.layout.FlexViewGroup
import kotlinx.serialization.json.*
import kotlin.math.*

/** No document work in this loop: one Rust call, then native presentation writes. */
internal class MotionCoordinator:Choreographer.FrameCallback {
    val buffer=MotionBuffer()
    private val active=ArrayList<MotionPresentation>()
    private val loops=ArrayList<MotionPresentation>()
    private val textTransitions=ArrayList<TextLayoutCrossfade>()
    var targetLayout=false
    var preparingText=false
    private val hasWork get()=active.isNotEmpty()||textTransitions.isNotEmpty()
    private var scheduled=false
    private var realtime=System.nanoTime()/1e9
    private var clock=realtime
    var scale=1.0
    var paused=false
        set(value){now();field=value;realtime=System.nanoTime()/1e9;if(value){Choreographer.getInstance().removeFrameCallback(this);scheduled=false}else wake()}
    fun now():Double {val next=System.nanoTime()/1e9;if(!paused)clock+=(next-realtime)/scale.coerceAtLeast(.01);realtime=next;return clock}
    fun canLoop(p:MotionPresentation)=active.count {it!==p&&it.loop!=0}<64
    fun activate(p:MotionPresentation){if(!active.contains(p))active.add(p);wake()}
    private fun wake(){if(!paused&&!scheduled&&hasWork){scheduled=true;Choreographer.getInstance().postFrameCallback(this)}}
    fun trackLoop(p:MotionPresentation){if(p.plan?.looping!=0&&!p.ghost){if(!loops.contains(p))loops.add(p)}else loops.remove(p)}
    fun refreshLoopViewports(){val time=now();for(p in loops)p.refreshLoopViewport(time)}
    fun remove(p:MotionPresentation){loops.remove(p);deactivate(p)}
    fun deactivate(p:MotionPresentation){active.remove(p);if(!hasWork){Choreographer.getInstance().removeFrameCallback(this);scheduled=false}}
    fun crossfade(capture:TextLayoutCapture){
        val view=capture.view
        var ancestor:View?=view
        while(ancestor!=null){val motion=ancestor.getTag(R.id.relo_motion_presentation) as? MotionPresentation;if(motion!=null&&(!motion.policyAllowed||motion.plan?.disabled==true)){capture.bitmap.recycle();return};ancestor=ancestor.parent as? View}
        if(!view.isShown||abs(capture.width-view.width)<1&&capture.text==view.text.toString()&&capture.textSize==view.textSize){capture.bitmap.recycle();return}
        textTransitions.firstOrNull {it.view===view}?.let {textTransitions.remove(it);it.release()}
        val pixels=view.width.toLong()*view.height
        if(textTransitions.size>=64||pixels<=0||pixels>1_000_000||textTransitions.sumOf {it.pixels}+pixels+capture.bitmap.width.toLong()*capture.bitmap.height>4_000_000){capture.bitmap.recycle();return}
        val slot=buffer.allocate(doubleArrayOf(0.0),true)?:run {capture.bitmap.recycle();return}
        val bitmap=Bitmap.createBitmap(view.width,view.height,Bitmap.Config.ARGB_8888)
        val color=view.currentTextColor
        (view.getTag(R.id.relo_motion_appearance) as? MotionAppearance)?.let {view.setTextColor(it.foreground)}
        view.drawNativeText(Canvas(bitmap));view.setTextColor(color)
        val effect=TextLayoutCrossfade(view,capture.bitmap,bitmap,this,slot)
        view.crossfade=effect;view.setTag(R.id.relo_text_crossfade,effect);textTransitions.add(effect)
        buffer.set(slot,1.0,MotionPlan.compile("tween").settings,now(),true);wake()
    }
    fun cancelTextTransitions(){textTransitions.forEach {it.release()};textTransitions.clear()}
    fun cancelTextTransition(view:ReflowTextView){textTransitions.firstOrNull {it.view===view}?.let {textTransitions.remove(it);it.release()}}
    override fun doFrame(frameTimeNanos:Long){
        scheduled=false;val time=now();buffer.sample(time)
        var i=0
        while(i<active.size){val p=active[i];p.paint(time);if(!p.running){active.removeAt(i);p.completed?.invoke()}else i++}
        var j=0
        while(j<textTransitions.size){val text=textTransitions[j];if(!text.paint()){textTransitions.removeAt(j);text.release()}else j++}
        wake()
    }
    fun release(){cancelTextTransitions();Choreographer.getInstance().removeFrameCallback(this);scheduled=false;active.clear();loops.clear()}
}
// The renderer supports framework-only hosts without an AppCompat theme.
@android.annotation.SuppressLint("AppCompatCustomView")
internal class ReflowTextView(context:android.content.Context):TextView(context){
    var crossfade:TextLayoutCrossfade?=null
    override fun onDraw(canvas:Canvas){crossfade?.draw(canvas)?:super.onDraw(canvas)}
    // Snapshot glyphs without recursively capturing our crossfade or background.
    @android.annotation.SuppressLint("WrongCall")
    fun drawNativeText(canvas:Canvas)=super.onDraw(canvas)
}
internal data class TextLayoutCapture(val view:ReflowTextView,val bitmap:Bitmap,val width:Int,val text:String,val textSize:Float)
/** Two fixed text layouts; the shared Rust batch is the only animation clock. */
internal class TextLayoutCrossfade(val view:ReflowTextView,private val old:Bitmap,private val next:Bitmap,private val coordinator:MotionCoordinator,private val slot:Int){
    private val paint=Paint(Paint.ANTI_ALIAS_FLAG)
    val width get()=max(old.width,next.width)
    val height get()=max(old.height,next.height)
    val pixels get()=old.width.toLong()*old.height+next.width.toLong()*next.height
    fun draw(canvas:Canvas){val value=coordinator.buffer.value(slot);paint.alpha=((1-value)*255).roundToInt().coerceIn(0,255);canvas.drawBitmap(old,0f,0f,paint);paint.alpha=(value*255).roundToInt().coerceIn(0,255);canvas.drawBitmap(next,0f,0f,paint)}
    fun paint():Boolean {
        if(!view.isShown||!view.isAttachedToWindow)return false
        var ancestor:View?=view
        var layoutRunning=false
        while(ancestor!=null){val motion=ancestor.getTag(R.id.relo_motion_presentation) as? MotionPresentation;if(motion!=null&&(!motion.policyAllowed||motion.plan?.disabled==true))return false;if(motion?.layoutRunning==true)layoutRunning=true;ancestor=ancestor.parent as? View}
        view.invalidate()
        return coordinator.buffer.active(slot)||layoutRunning
    }
    fun release(){view.crossfade=null;view.setTag(R.id.relo_text_crossfade,null);view.invalidate();coordinator.buffer.free(slot);old.recycle();next.recycle()}
}
internal class MotionPresentation(val view:View,val coordinator:MotionCoordinator) {
    private val buffer get()=coordinator.buffer
    private val slots=IntArray(34){-1}
    val values=DoubleArray(34)
    private var targets=DoubleArray(34)
    private var phaseSizePending=false
    private var phaseRadiusPending=false
    private var phaseActive=false
    private var foregroundViews=emptyList<View>()
    private var foregroundRevision:Long?=null
    private var foregroundDirty=true
    fun foregroundNeedsUpdate(revision:Long)=slots[17]>=0&&(foregroundDirty||foregroundRevision!=revision)
    fun foregroundRecipients(views:List<View>,revision:Long){foregroundViews=views;foregroundRevision=revision;foregroundDirty=false;for(i in 17..20)lastPaint[i]=Double.NaN}
    private var lastPaint=DoubleArray(34){Double.NaN}
    private var loopPhase=0.0
    var plan:MotionPlan?=null
    private var appearance:MotionAppearance?=null
    var initialized=false;private var shown=true;var enabled=true;private set
    var policyAllowed=true
    private var pendingVelocities:DoubleArray?=null
    var ghost=false;var completed:(()->Unit)?=null
    var naturalHeight=0.0
    var measuringNatural=false
    var heightReveal=false
    private var intrinsicHeight=true
    private var measuredSize=false
    var loop=0;private var loopStart=coordinator.now()
    private var layoutPending=false;private var oldX=0;private var oldY=0
    private var globalLayout=false
    private val position=IntArray(2)
    private val viewport=Rect()
    val running get()=loop!=0||slots.any {it>=0&&buffer.active(it)}
    val layoutRunning get()=(21..28).any {slots[it]>=0&&buffer.active(slots[it])}
    val layoutTargets get()=targets.copyOfRange(21,27)
    val layoutVisible get()=shown||running
    val retainsGeometry get() = !shown && running && plan?.let { it.mask and 64 == 0 && it.enterTarget.width == null && it.enterTarget.height == null && it.exitTarget.width == null && it.exitTarget.height == null } == true
    val width:Float? get()=if(!(heightReveal&&plan?.enterTarget?.width==null&&plan?.exitTarget?.width==null)&&slots[27]>=0&&buffer.active(slots[27]))values[27].toFloat()else null
    val height:Float? get()=if(slots[28]>=0&&buffer.active(slots[28]))values[28].toFloat()else null
    private val visualWidth get()=((view as? PopupHost)?.childrenHost?:view).width
    private val visualHeight get()=((view as? PopupHost)?.childrenHost?:view).height
    private val density get()=view.resources.displayMetrics.density.toDouble()
    private val layoutObserver=View.OnLayoutChangeListener {_,l,t,r,b,ol,ot,_,_->geometry(l,t,r-l,b-t,ol,ot)}
    init {view.setTag(R.id.relo_motion_presentation,this);view.addOnLayoutChangeListener(layoutObserver);(view as? PopupHost)?.childrenHost?.addOnLayoutChangeListener(layoutObserver)}
    fun release(){view.removeOnLayoutChangeListener(layoutObserver);(view as? PopupHost)?.childrenHost?.removeOnLayoutChangeListener(layoutObserver);coordinator.remove(this);for(i in slots)if(i>=0)buffer.free(i);slots.fill(-1);view.setTag(R.id.relo_motion_presentation,null);completed=null}
    private fun color(c:Int)=buffer.color(doubleArrayOf(Color.red(c)/255.0,Color.green(c)/255.0,Color.blue(c)/255.0,Color.alpha(c)/255.0))
    private fun endpoint(e:MotionEndpoint,base:DoubleArray,theme:RemoteTheme):DoubleArray {
        val out=base.copyOf()
        for(i in 0..4)e.transform[i]?.let {out[i+1]=it*(if(i<2&&e.full[i])if(i==0)visualWidth/density else visualHeight/density else 1.0)}
        if(e.logicalX&&view.layoutDirection==View.LAYOUT_DIRECTION_RTL)out[1]=-out[1]
        e.opacity?.let {out[0]=it};e.borderWidth?.let {out[7]=it};e.shadow?.let {out[8]=it};e.width?.let {out[27]=it};e.height?.let {out[28]=it}
        e.radius?.let {out[6]=(theme.radii[it]?:mapOf("none" to 0f,"sm" to 4f,"md" to 6f,"lg" to 8f,"xl" to 12f,"2xl" to 16f,"full" to 999f)[it]?:0f).toDouble()}
        if (e.radius != null) {
            val layout = com.relo_ui.core.layout.LayoutStyle.parse(plan?.style ?: "")
            val width = e.width ?: layout.width?.resolve(null)?.toDouble() ?: visualWidth / density
            val height = e.height ?: layout.height?.resolve(null)?.toDouble() ?: visualHeight / density
            if (width > 0 && height > 0 || e.width == 0.0 || e.height == 0.0) out[6] = max(0.0, min(out[6], min(width, height) / 2))
        }
        for((offset,name)in listOf(9 to e.background,13 to e.border,17 to e.foreground))if(name!=null)color(theme.color(view.context,name)).copyInto(out,offset)
        return out
    }
    fun update(node:RenderNode,p:MotionPlan,theme:RemoteTheme,allow:Boolean){
        val a=view.getTag(R.id.relo_motion_appearance) as? MotionAppearance ?: return
        intrinsicHeight=com.relo_ui.core.layout.LayoutStyle.parse(p.style).height==null
        appearance=a;foregroundDirty=true;lastPaint.fill(Double.NaN);plan=p;val now=coordinator.now();buffer.sample(now)
        val target=DoubleArray(34)
        target[0]=view.alpha.toDouble();for(i in 0..4)target[i+1]=p.transform[i]*(if(i<2&&p.full[i])if(i==0)visualWidth/density else visualHeight/density else 1.0)
        if(p.logicalX&&view.layoutDirection==View.LAYOUT_DIRECTION_RTL)target[1]=-target[1]
        target[6]=a.radius.toDouble()
        if(a.radius>=999f){val layout=com.relo_ui.core.layout.LayoutStyle.parse(p.style);val w=layout.width?.resolve(null)?.toDouble()?:view.width/density;val h=layout.height?.resolve(null)?.toDouble()?:view.height/density;if(w>0&&h>0)target[6]=min(w,h)/2}
        target[7]=a.borderWidth.toDouble();target[8]=if(a.elevation>0)1.0 else 0.0
        color(a.background).copyInto(target,9);color(a.border).copyInto(target,13);color(a.foreground).copyInto(target,17)
        target[21]=(view.paddingLeft-view.layoutBorder)/density;target[22]=(view.paddingTop-view.layoutBorder)/density;target[23]=(view.paddingRight-view.layoutBorder)/density;target[24]=(view.paddingBottom-view.layoutBorder)/density
        (view as? FlexViewGroup)?.let {target[25]=it.style.gapX.toDouble();target[26]=it.style.gapY.toDouble()}
        val requested=node.shown&&(node.type!="Popup"||(node.props["value"] as? JsonPrimitive)?.booleanOrNull==true)
        val first=!initialized;val visibilityChanged=initialized&&shown!=requested
        enabled=allow&&!p.disabled
        val transition=MotionTransition.resolve(p,initialized,shown,phaseActive,requested,enabled,running,requested)
        if(transition.heightReveal)heightReveal=true
        if(view is FlexViewGroup)view.style=com.relo_ui.core.layout.LayoutStyle.parse(p.style)
        if(enabled&&requested&&(first||visibilityChanged)&&p.enterTarget.full.any {it})phaseSizePending=true
        if(p.mask and 64 != 0||p.enterTarget.height!=null||p.exitTarget.height!=null){
            val layout=com.relo_ui.core.layout.LayoutStyle.parse(p.style)
            naturalHeight=(layout.height?.resolve(null)?.toDouble()?:view.measuredHeight/density)
            target[27]=layout.width?.resolve(null)?.toDouble()?:view.measuredWidth/density;target[28]=if(node.shown)naturalHeight else 0.0
        }
        when(view){is android.widget.ProgressBar->target[29]=view.progress.toDouble()/max(1,view.max);is ScrollbarView->target[29]=node.props["value"]?.jsonPrimitive?.doubleOrNull?:0.0;is RangeView->target[29]=(node.props["value"] as? JsonPrimitive)?.doubleOrNull?:(node.props["value"] as? JsonArray)?.firstOrNull()?.jsonPrimitive?.double?:0.0}
        targets=target
        phaseActive=transition.phaseActive
        if(first){val initial=if(transition.seedEnter)endpoint(p.enterTarget,target,theme)else target;initial.copyInto(values);phaseRadiusPending=transition.seedEnter&&initial[6]>=999;initialized=true}
        if(transition.resetVelocity){endpoint(p.enterTarget,target,theme).copyInto(values);phaseRadiusPending=values[6]>=999;pendingVelocities=DoubleArray(34)}
        val final=if(transition.useExit)endpoint(p.exitTarget,target,theme)else target
        val settings=transition.settings(p)
        for(i in 0..29){
            val eligible=transition.selects(i)
            if(eligible&&slots[i]<0){
                if(i==9||i==13||i==17){val slot=buffer.allocate(values.copyOfRange(i,i+4),true,true);if(slot!=null)for(j in 0..3)slots[i+j]=slot+j}
                else if(i !in intArrayOf(10,11,12,14,15,16,18,19,20))slots[i]=buffer.allocate(doubleArrayOf(values[i]),i==0||i==8)?:-1
            }
            if(slots[i]>=0){pendingVelocities?.let {buffer.seed(slots[i],values[i],it[i])};buffer.set(slots[i],final[i],settings,now,transition.animates(i)&&(i!=29||!(view is RangeView&&view.tracking)&&!(view is ScrollbarView&&view.dragging)&&node.props["value"]!=JsonNull),if(i==6||i==7||i in 21..28)0.0 else null);values[i]=buffer.value(slots[i])}else values[i]=final[i]
        }
        if(view is PopupHost)completed=if(requested)null else { {view.finishMotion()} }
        shown=requested;coordinator.trackLoop(this)
        refreshLoopViewport(now)
        val rangeValues=node.props["value"] as? JsonArray
        if(view is RangeView&&rangeValues?.size==2&&p.mask and 256!=0){val value=rangeValues.last().jsonPrimitive.double;if(slots[32]<0)slots[32]=buffer.allocate(doubleArrayOf(value))?:-1;if(slots[32]>=0)buffer.set(slots[32],value,p.settings,now,enabled&&!view.tracking)}
        if(!enabled||!p.layout)for(i in 30..31)if(slots[i]>=0){buffer.set(slots[i],0.0,p.settings,now,false);values[i]=0.0}
        pendingVelocities=null
        view.visibility=if(layoutVisible)View.VISIBLE else View.GONE
        buffer.sample(now);paint(now);if(running)coordinator.activate(this)
    }
    fun handoff(next:MotionPresentation){buffer.sample(coordinator.now());for(i in slots.indices)if(slots[i]>=0)values[i]=buffer.value(slots[i]);values.copyInto(next.values);next.initialized=true;next.shown=shown;next.pendingVelocities=DoubleArray(34){if(slots[it]>=0)buffer.velocity(slots[it])else 0.0};plan?.let {p->for(i in 30..31)if(slots[i]>=0){val slot=buffer.allocate(doubleArrayOf(values[i]));if(slot!=null){next.slots[i]=slot;buffer.seed(slot,values[i],buffer.velocity(slots[i]));buffer.set(slot,0.0,p.settings,coordinator.now(),enabled)}else next.values[i]=0.0}}}
    fun refreshLoopViewport(now:Double){
        val p=plan?:return
        if(p.looping==0&&loop==0)return
        val next=if(enabled&&shown&&!ghost&&view.isShown&&view.getGlobalVisibleRect(viewport)&&!viewport.isEmpty&&coordinator.canLoop(this))p.looping else 0
        if(next==loop)return
        if(loop!=0)loopPhase=now-loopStart
        if(next!=0)loopStart=now-loopPhase
        loop=next
        if(loop!=0&&slots[33]<0)slots[33]=buffer.allocate(doubleArrayOf(if(loop==1)0.0 else 1.0))?:-1
        if(slots[33]>=0)buffer.loop(slots[33],loop,loopStart)else loop=0
        if(running)coordinator.activate(this)else coordinator.deactivate(this)
    }
    private fun geometry(x:Int,y:Int,w:Int,h:Int,oldLeft:Int,oldTop:Int){
        if(coordinator.targetLayout)return
        val p=plan?:return
        refreshLoopViewport(coordinator.now())
        if (w > 0 && h > 0) {
            val radius = min(w, h) / density / 2
            if ((appearance?.radius ?: 0f) >= 999 && targets[6] != radius) {
                targets[6] = radius
                if (slots[6] >= 0) buffer.set(slots[6], radius, p.settings, coordinator.now(), false) else values[6] = radius
            }
            if (phaseRadiusPending) {
                phaseRadiusPending = false
                if (slots[6] >= 0) {
                    buffer.seed(slots[6], radius, 0.0)
                    buffer.set(slots[6], targets[6], p.enterSettings, coordinator.now(), enabled)
                } else values[6] = radius
                if (running) coordinator.activate(this)
            }
            paint(coordinator.now())
        }
        if(!layoutPending&&!p.full.any {it}&&!phaseSizePending)return
        if(phaseSizePending){var ready=true;for(i in 0..1)if(p.enterTarget.full[i]){val extent=(if(i==0)w else h)/density;val slot=slots[i+1];if(extent>0&&slot>=0){val sign=if(i==0&&p.enterTarget.logicalX&&view.layoutDirection==View.LAYOUT_DIRECTION_RTL)-1.0 else 1.0;buffer.seed(slot,(p.enterTarget.transform[i]?:0.0)*extent*sign,0.0);buffer.set(slot,targets[i+1],p.enterSettings,coordinator.now(),enabled)}else ready=false};phaseSizePending=!ready;if(running)coordinator.activate(this)}
        if(globalLayout)view.getLocationOnScreen(position)
        val currentX=if(globalLayout)position[0]-view.translationX.roundToInt()else x
        val currentY=if(globalLayout)position[1]-view.translationY.roundToInt()else y
        if(layoutPending){layoutPending=false;val now=coordinator.now();buffer.sample(now);for((i,delta)in listOf(30 to (oldX-currentX)/density,31 to (oldY-currentY)/density))if(abs(delta)>.1){if(slots[i]<0)slots[i]=buffer.allocate(doubleArrayOf(0.0))?:-1;if(slots[i]>=0){buffer.rebase(slots[i],delta,p.settings,now,enabled)}};if(running)coordinator.activate(this)}
        for(i in 0..1)if(p.full[i]){val value=p.transform[i]*(if(i==0)w/density else h/density)*(if(i==0&&p.logicalX&&view.layoutDirection==View.LAYOUT_DIRECTION_RTL)-1.0 else 1.0);if(slots[i+1]>=0)buffer.set(slots[i+1],value,p.settings,coordinator.now(),false);values[i+1]=value}
        paint(coordinator.now())
    }
    fun prepareLayout(global:Boolean=false){if(plan?.layout!=true||!enabled)return;globalLayout=global;if(global){view.getLocationOnScreen(position);oldX=position[0]-view.translationX.roundToInt();oldY=position[1]-view.translationY.roundToInt()}else{oldX=view.left;oldY=view.top};layoutPending=true}
    fun layoutCommitted(){geometry(view.left,view.top,view.width,view.height,view.left,view.top)}
    /** Authored target geometry comes from Rust under the actual parent constraint. */
    fun measuredSize(width: Double, height: Double) {
        val p = plan ?: return
        if (p.mask and 64 == 0 && p.enterTarget.width == null && p.enterTarget.height == null && p.exitTarget.width == null && p.exitTarget.height == null) return
        val snap = !measuredSize && view.width == 0 && !heightReveal && !phaseActive
        measuredSize = true
        if (shown) naturalHeight = height
        val final = doubleArrayOf(if (!shown) p.exitTarget.width ?: width else width, if (!shown) p.exitTarget.height ?: 0.0 else height)
        val settings = if (!shown) p.exitSettings else if (phaseActive) p.enterSettings else p.settings
        for (i in 27..28) {
            val value = final[i - 27]
            if (slots[i] < 0 || targets[i] == value && !snap) continue
            targets[i] = value
            val revealWidth = i == 27 && heightReveal && p.enterTarget.width == null && p.exitTarget.width == null
            buffer.set(slots[i], value, settings, coordinator.now(), enabled && !snap && !revealWidth, 0.0)
            if (snap) values[i] = value
        }
        paint(coordinator.now())
        if (running) coordinator.activate(this)
    }
    /** Intrinsic height follows the current width/padding constraints; Rust preserves velocity. */
    fun measuredHeight(height:Double){
        val p=plan?:return
        if(measuringNatural||!shown||p.mask and 64==0||!intrinsicHeight)return
        naturalHeight=height
        if(slots[28]>=0&&targets[28]!=height){
            targets[28]=height
            buffer.set(slots[28],height,if(phaseActive)p.enterSettings else p.settings,coordinator.now(),enabled,0.0)
            if(running)coordinator.activate(this)
        }
    }
    fun paint(now:Double){
        for(i in slots.indices)if(slots[i]>=0)values[i]=buffer.value(slots[i])
        if(shown&&height==null)heightReveal=false
        var alpha=values[0];var rotation=values[5]
        if(loop==1&&slots[33]>=0)rotation+=values[33];if(loop==2&&slots[33]>=0)alpha*=values[33]
        val visual=(view as? PopupHost)?.childrenHost?:view
        (view as? PopupHost)?.presentBackdrop(alpha.toFloat())
        visual.alpha=alpha.toFloat();visual.translationX=((values[1]+values[30])*density).toFloat();visual.translationY=((values[2]+values[31])*density).toFloat();visual.scaleX=values[3].toFloat();visual.scaleY=values[4].toFloat();visual.rotation=rotation.toFloat()
        plan?.let {visual.pivotX=(it.origin[0]*visual.width).toFloat();visual.pivotY=(it.origin[1]*visual.height).toFloat()}
        val shape=appearance?.shape
        shape?.cornerRadius=(values[6]*density).toFloat()
        fun c(i:Int):Int {
            fun v(j:Int)=(buffer.display(slots[i+j])*255).roundToInt().coerceIn(0,255)
            return Color.argb(v(3),v(0),v(1),v(2))
        }
        if(slots[9]>=0&&(9..12).any {values[it]!=lastPaint[it]})shape?.setColor(c(9))
        if((slots[13]>=0||slots[7]>=0)&&(lastPaint[7]!=values[7]||(13..16).any {values[it]!=lastPaint[it]})){
            val border = if(slots[13]>=0)c(13)else appearance?.border?:Color.TRANSPARENT
            if (shape is MotionShapeDrawable) shape.presentStroke((values[7]*density).toFloat(), border)
            else shape?.setStroke((values[7]*density).roundToInt(), border)
        }
        if(slots[17]>=0&&(17..20).any {values[it]!=lastPaint[it]}){val fg=c(17);for(recipient in foregroundViews){(recipient as? TextView)?.setTextColor(fg);(recipient as? PathIconView)?.let {it.color=fg;it.invalidate()};(recipient as? ScrollbarView)?.let {it.color=fg;it.invalidate()}}}
        if(slots[8]>=0)view.elevation=(values[8]*density).toFloat()
        if(slots[21]>=0&&(21..26).any {values[it]!=lastPaint[it]}){view.setContentPadding((values[21]*density).roundToInt(),(values[22]*density).roundToInt(),(values[23]*density).roundToInt(),(values[24]*density).roundToInt());(view as? FlexViewGroup)?.let {it.style=it.style.copy(gapX=values[25].toFloat(),gapY=values[26].toFloat());it.requestLayout()}}
        if((slots[27]>=0||slots[28]>=0)&&(values[27]!=lastPaint[27]||values[28]!=lastPaint[28])){view.requestLayout();(view.parent as? View)?.requestLayout()}
        if(slots[29]>=0){when(view){is android.widget.ProgressBar->view.progress=(values[29]*view.max).roundToInt();is ScrollbarView->view.present(values[29]);is RangeView->view.present(values[29],if(slots[32]>=0)values[32]else null)}}
        if(!phaseSizePending&&(0..29).none {slots[it]>=0&&buffer.active(slots[it])})phaseActive=false
        values.copyInto(lastPaint)
        if(!shown&&!running&&!ghost){view.visibility=View.GONE;(view as? PopupHost)?.finishMotion()}
    }
}

/** Retained non-size exits keep their last physical subtree frames. */
internal fun View.preservesExitGeometry(): Boolean {
    var current: View? = this
    while (current != null) {
        if ((current.getTag(R.id.relo_motion_presentation) as? MotionPresentation)?.retainsGeometry == true) return true
        current = current.parent as? View
    }
    return false
}
