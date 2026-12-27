package dev.starmark.starmark.geometry

import kotlin.math.*

/** Platform-independent boundary shared by Compose and Android masks. Coordinates are pixels. */
interface G2PathSink {
    fun moveTo(x: Float, y: Float)
    fun lineTo(x: Float, y: Float)
    fun cubicTo(x1: Float, y1: Float, x2: Float, y2: Float, x: Float, y: Float)
    fun arcTo(centerX: Float, centerY: Float, radius: Float, startDegrees: Float, sweepDegrees: Float)
    fun close()
}

enum class G2CornerProfile { Miuix, Circular, MiuixSurface }

object G2CornerGeometry {
    const val EXTENSION = 1.1f
    private const val STRAIGHT_EXTENSION = .15
    private const val CIRCLE_CONTROL = .5522847498307936
    private const val MIUIX_CONTROL = .643

    // Unit-space geometry is identical at every density and during resizing.
    // Keep just the three common immutable pieces. Short and blended joins use
    // the original continuous calculation, without a cache per animation frame.
    private val circularJoin = shoulder(null, 1.0)
    private val miuixJoin = shoulder(MIUIX_CONTROL, 1.0)
    private val miuixCenter = middleCurve(MIUIX_CONTROL, 1.0, 1.0)

    private fun surfaceBlend(extent: Double, halfMin: Double) =
        ((extent / halfMin - .7853982) / (1 - .7853982)).coerceIn(0.0, 1.0)

    /** Enclosing optical round rect for the visible surface cubic. The limiting
     * radii are .88385 of the Miuix extent and .99888 for its circular cubic.
     * Round down at both ends to keep subpixel material available to the G2 mask. */
    internal fun enclosingSurfaceRadius(width: Float, height: Float, radius: Float): Float {
        val half = minOf(width, height) / 2f
        if (half <= 0f) return 0f
        val extent = (radius * EXTENSION).coerceAtMost(half)
        if (extent == half) return half
        val blend = surfaceBlend(extent.toDouble(), half.toDouble())
        return (extent * (.883 + .115 * blend)).toFloat()
    }

    fun write(sink: G2PathSink, width: Float, height: Float, radius: Float,
        extension: Float = EXTENSION, profile: G2CornerProfile = G2CornerProfile.Miuix) =
        write(sink, width, height, radius, radius, radius, radius, extension, profile)

    /**
     * Approved local joins: circular ends retain the original circle beyond 15 degrees;
     * Miuix retains its original t=.12..88 section. Only actual straight junctions change.
     * Space is taken from the adjacent straight edge, never from another corner's radius.
     */
    fun write(sink: G2PathSink, width: Float, height: Float,
        topLeft: Float, topRight: Float, bottomRight: Float, bottomLeft: Float,
        extension: Float = EXTENSION, profile: G2CornerProfile = G2CornerProfile.Miuix) {
        if (!width.isFinite() || !height.isFinite() || width <= 0 || height <= 0) return
        val ext = if (extension.isFinite()) extension.coerceIn(1f, 2f) else EXTENSION
        val halfMin = minOf(width, height) / 2f
        fun extent(r: Float) = if (r.isFinite()) (r.coerceAtLeast(0f) * ext).coerceAtMost(halfMin).toDouble() else 0.0
        val a=extent(topLeft); val b=extent(topRight); val c=extent(bottomRight); val d=extent(bottomLeft)
        fun budget(length: Float, first: Double, second: Double): Double {
            val wanted=STRAIGHT_EXTENSION*(first+second)
            return if (wanted==0.0) 0.0 else ((length-first-second)/wanted).coerceIn(0.0,1.0)
        }
        val top=budget(width,a,b); val right=budget(height,b,c)
        val bottom=budget(width,c,d); val left=budget(height,d,a)
        fun control(r: Double): Double? = when (profile) {
            G2CornerProfile.Circular -> null
            G2CornerProfile.Miuix -> MIUIX_CONTROL
            G2CornerProfile.MiuixSurface -> {
                val blend=surfaceBlend(r, halfMin.toDouble())
                if (blend==1.0) null else MIUIX_CONTROL+(CIRCLE_CONTROL-MIUIX_CONTROL)*blend
            }
        }
        fun line(x: Double,y: Double) = sink.lineTo(x.toFloat(),y.toFloat())
        sink.moveTo((a*(1+STRAIGHT_EXTENSION*top)).toFloat(),0f)
        line(width-b*(1+STRAIGHT_EXTENSION*top),0.0)
        corner(sink,width-b,0.0,b,1,0,control(b),top,right)
        line(width.toDouble(),height-c*(1+STRAIGHT_EXTENSION*right))
        corner(sink,width.toDouble(),height-c,c,0,1,control(c),right,bottom)
        line(d*(1+STRAIGHT_EXTENSION*bottom),height.toDouble())
        corner(sink,d,height.toDouble(),d,-1,0,control(d),bottom,left)
        line(0.0,a*(1+STRAIGHT_EXTENSION*left))
        corner(sink,0.0,a,a,0,-1,control(a),left,top)
        sink.close()
    }

    private data class Point(val x: Double,val y: Double) {
        operator fun plus(p: Point)=Point(x+p.x,y+p.y)
        operator fun minus(p: Point)=Point(x-p.x,y-p.y)
        operator fun times(k: Double)=Point(x*k,y*k)
    }
    private data class Shoulder(val q: Point,val a: Double,val b: Double)
    private fun point(c: Double,t: Double)=Point(
        3*(1-t).pow(2)*t*c+3*(1-t)*t*t+t*t*t,
        3*(1-t)*t*t*(1-c)+t*t*t)
    private fun velocity(c: Double,t: Double)=Point(
        3*((1-t).pow(2)*c+2*(1-t)*t*(1-c)),
        3*(2*(1-t)*t*(1-c)+t*t*c))

    private fun shoulder(c: Double?,scale: Double): Shoulder {
        if (c==null) {
            val theta=PI/12*scale
            val h=tan(theta/2)
            return Shoulder(Point(sin(theta),2*sin(theta/2).pow(2)),h-1.5*h*h/sin(theta),h)
        }
        val t=.12*scale
        val q=point(c,t); val v=velocity(c,t)
        val ax=6*((1-t)*(1-2*c)+t*(c-1))
        val ay=6*((1-t)*(1-c)+t*(2*c-1))
        val curvature=(v.x*ay-v.y*ax)/(v.x*v.x+v.y*v.y).pow(1.5)
        val b=q.x-v.x*q.y/v.y
        val distance=hypot(q.x-b,q.y)
        return Shoulder(q,b-1.5*curvature*distance.pow(3)/q.y,b)
    }

    private fun join(c: Double?, scale: Double): Shoulder? = when {
        scale <= 0.0 -> null
        scale == 1.0 && c == null -> circularJoin
        scale == 1.0 && c == MIUIX_CONTROL -> miuixJoin
        else -> shoulder(c, scale)
    }

    private data class Curve(val first: Point, val second: Point, val end: Point)

    private fun middleCurve(c: Double, startScale: Double, endScale: Double): Curve {
        val t0 = .12 * startScale
        val t1 = 1 - .12 * endScale
        val dt = (t1 - t0) / 3
        val end = point(c, t1)
        return Curve(point(c, t0) + velocity(c, t0) * dt, end - velocity(c, t1) * dt, end)
    }

    private fun corner(sink: G2PathSink,x: Double,y: Double,r: Double,ux: Int,uy: Int,
        c: Double?,startScale: Double,endScale: Double) {
        if (r<=0.0) return
        fun px(a: Double, b: Double) = (x + (ux * a - uy * b) * r).toFloat()
        fun py(a: Double, b: Double) = (y + (uy * a + ux * b) * r).toFloat()
        fun cubic(ax: Double, ay: Double, bx: Double, by: Double, qx: Double, qy: Double) =
            sink.cubicTo(px(ax, ay), py(ax, ay), px(bx, by), py(bx, by), px(qx, qy), py(qx, qy))
        val start = join(c, startScale)
        val end = if (startScale == endScale) start else join(c, endScale)
        if (start != null) cubic(start.a, 0.0, start.b, 0.0, start.q.x, start.q.y)
        if(c==null) {
            val rotation = if (ux == -1) 180 else uy * 90
            sink.arcTo(px(0.0, 1.0),py(0.0, 1.0),r.toFloat(),(rotation-90+15*startScale).toFloat(),
                (90-15*startScale-15*endScale).toFloat())
        } else {
            val curve = if (c == MIUIX_CONTROL && startScale == 1.0 && endScale == 1.0) miuixCenter
                else middleCurve(c, startScale, endScale)
            cubic(curve.first.x, curve.first.y, curve.second.x, curve.second.y, curve.end.x, curve.end.y)
        }
        if (end != null) cubic(1.0, 1-end.b, 1.0, 1-end.a, 1.0, 1+STRAIGHT_EXTENSION*endScale)
    }
}
