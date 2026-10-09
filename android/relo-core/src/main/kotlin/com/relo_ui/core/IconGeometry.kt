package com.relo_ui.core

import kotlin.math.*
import kotlinx.serialization.json.*
import com.relo_ui.internal.rust.parseIconGeometry

/** Geometry only: no XML, resources, references, scripts or external renderer. */
data class IconCommand(val kind: Char, val values: List<Double>)
data class IconGeometry(val commands: List<IconCommand>) {
    companion object {
        private val cache = object : LinkedHashMap<List<String>, IconGeometry>(64, .75f, true) {}
        @Synchronized fun cached(paths: List<String>): IconGeometry {
            cache[paths]?.let { return it }
            val result = parse(paths)
            val key = paths.toList(); cache[key] = result
            fun bytes() = cache.entries.sumOf { (k,v) -> k.sumOf { it.length } + v.commands.sumOf { 8 + it.values.size * 8 } }
            while (cache.size > 64 || bytes() > 512 * 1024) cache.remove(cache.keys.first())
            return result
        }
        fun parse(paths: List<String>): IconGeometry {
            val commands=Json.parseToJsonElement(rustCall {parseIconGeometry(paths)}).jsonArray
            return IconGeometry(commands.map {value->val c=value.jsonObject;IconCommand(c.getValue("kind").jsonPrimitive.content.single(),c.getValue("values").jsonArray.map {it.jsonPrimitive.double})})
        }
        internal fun legacyParse(paths:List<String>):IconGeometry {
            if(paths.size !in 1..64 || paths.sumOf { it.toByteArray(Charsets.UTF_8).size } > 16*1024) fail("Icon source limit", "limitExceeded")
            val out = mutableListOf<IconCommand>();var geometryBytes=0
            fun add(kind:Char,vararg v:Double) {
                if (v.any { !it.isFinite() || abs(it)>4096 }) fail("Icon coordinate limit")
                geometryBytes+=8+v.size*8;out += IconCommand(kind,v.toList())
                if(out.size>2048 || geometryBytes>32*1024) fail("Icon segment limit", "limitExceeded")
            }
            for(source in paths) {
                var i=0; var command=' ';var prior=' '; var x=0.0;var y=0.0;var sx=0.0;var sy=0.0;var cx=0.0;var cy=0.0
                fun space(){while(i<source.length && source[i] in " \n\t\r")i++}
                fun flag():Double { space();if(i<source.length&&source[i]==','){i++;space()};if(i==source.length||source[i] !in "01")fail("Invalid arc flag");return (source[i++]-'0').toDouble() }
                fun num():Double {
                    space();if(i<source.length && source[i]==','){i++;space()}
                    val match=Regex("[+-]?(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?").find(source,i)
                    if(match==null || match.range.first!=i)fail("Invalid icon number")
                    i=match.range.last+1;val v=match.value.toDoubleOrNull()?:fail("Invalid icon number")
                    if(!v.isFinite()||abs(v)>4096)fail("Icon coordinate limit");return v
                }
                var first=true
                while(true) {
                    space();if(i==source.length)break
                    if(source[i].isLetter()) {command=source[i++];if(command !in "MmLlHhVvCcSsQqTtAaZz")fail("Invalid icon command");space();if(i<source.length&&source[i]==',')fail("Unexpected icon comma")}
                    else if(command==' '||command.uppercaseChar()=='Z')fail("Expected icon command")
                    val c=command.uppercaseChar();val rel=command.isLowerCase()
                    if(first&&c!='M')fail("Path must start with move");first=false
                    fun px(v:Double)=if(rel)x+v else v
                    fun py(v:Double)=if(rel)y+v else v
                    when(c) {
                        'M','L'->{val nx=px(num());val ny=py(num());add(c,nx,ny);x=nx;y=ny;if(c=='M'){sx=x;sy=y;command=if(rel)'l' else 'L'}}
                        'H'->{x=px(num());add('L',x,y)}
                        'V'->{y=py(num());add('L',x,y)}
                        'C','S'->{val ax=if(c=='C')px(num())else if(prior in "CS")2*x-cx else x;val ay=if(c=='C')py(num())else if(prior in "CS")2*y-cy else y;val bx=px(num());val by=py(num());val nx=px(num());val ny=py(num());add('C',ax,ay,bx,by,nx,ny);cx=bx;cy=by;x=nx;y=ny}
                        'Q','T'->{val ax=if(c=='Q')px(num())else if(prior in "QT")2*x-cx else x;val ay=if(c=='Q')py(num())else if(prior in "QT")2*y-cy else y;val nx=px(num());val ny=py(num());add('Q',ax,ay,nx,ny);cx=ax;cy=ay;x=nx;y=ny}
                        'A'->{var rx=num();var ry=num();if(rx<0||ry<0)fail("Invalid arc radius");val rotation=num();val large=flag();val sweep=flag();if(large !in listOf(0.0,1.0)||sweep !in listOf(0.0,1.0))fail("Invalid arc flag");val nx=px(num());val ny=py(num())
                            if(rx==0.0||ry==0.0)add('L',nx,ny)
                            else if(x!=nx||y!=ny) {
                                val phi=rotation%360*PI/180;val cp=cos(phi);val sp=sin(phi);val dx=(x-nx)/2;val dy=(y-ny)/2;val xp=cp*dx+sp*dy;val yp=-sp*dx+cp*dy
                                val scale=xp*xp/(rx*rx)+yp*yp/(ry*ry);if(scale>1){rx*=sqrt(scale);ry*=sqrt(scale)};if(!rx.isFinite()||!ry.isFinite()||rx>4096||ry>4096)fail("Arc radius limit")
                                val factor=(if(large==sweep)-1 else 1)*sqrt(max(0.0,(rx*rx*ry*ry-rx*rx*yp*yp-ry*ry*xp*xp)/(rx*rx*yp*yp+ry*ry*xp*xp)))
                                val acx=factor*rx*yp/ry;val acy=-factor*ry*xp/rx;val ox=cp*acx-sp*acy+(x+nx)/2;val oy=sp*acx+cp*acy+(y+ny)/2
                                val start=atan2((yp-acy)/ry,(xp-acx)/rx);var delta=atan2((-yp-acy)/ry,(-xp-acx)/rx)-start
                                if(sweep==0.0&&delta>0)delta-=2*PI;if(sweep==1.0&&delta<0)delta+=2*PI
                                val n=ceil(abs(delta)/(PI/2)).toInt().coerceIn(1,4)
                                fun point(t:Double)=Pair(ox+cp*rx*cos(t)-sp*ry*sin(t),oy+sp*rx*cos(t)+cp*ry*sin(t))
                                fun tangent(t:Double)=Pair(-cp*rx*sin(t)-sp*ry*cos(t),-sp*rx*sin(t)+cp*ry*cos(t))
                                for(j in 0 until n){val a=start+j*delta/n;val b=a+delta/n;val k=4.0/3*tan((b-a)/4);val p=point(a);val q=point(b);val u=tangent(a);val v=tangent(b);add('C',p.first+k*u.first,p.second+k*u.second,q.first-k*v.first,q.second-k*v.second,if(j==n-1)nx else q.first,if(j==n-1)ny else q.second)}
                            };x=nx;y=ny
                        }
                        'Z'->{add('Z');x=sx;y=sy}
                    }
                    prior=c
                }
                if(first)fail("Empty icon path")
            }
            return IconGeometry(out.toList())
        }
    }
}
