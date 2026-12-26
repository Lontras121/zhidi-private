package com.lontras.zhidi

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*

private val edge=Color(0xFF171D29)
private fun DrawScope.screen(w:Float,h:Float,round:Float) {
    val clip=Path().apply { addRoundRect(RoundRect(Rect(0f,0f,w,h), CornerRadius(round))) }
    clipPath(clip) {
        drawRect(Brush.linearGradient(listOf(Color(0xFFB4F1FF),Color(0xFF4AB6FB),Color(0xFF4365E8))),size=Size(w,h))
        val wave=Path().apply {
            moveTo(-2f,h*.71f)
            cubicTo(w*.43f,h*.92f,w*.5f,h*.15f,w*1.1f,h*.1f)
            lineTo(w*1.1f,h*1.1f);lineTo(-1f,h*1.1f);close()
        }
        drawPath(wave,Brush.linearGradient(listOf(Color(0xFF00AFFF),Color(0xFF1237AC)),end=Offset(w,h)))
        val next=Path().apply {
            moveTo(-2f,h*.63f);cubicTo(w*.26f,h*.37f,w*.62f,h*1.27f,w+1,h*.4f)
            lineTo(w+1,h+1);lineTo(-2f,h+1);close()
        }
        drawPath(next,Brush.linearGradient(listOf(Color(0xFF2149D0),Color(0xFF6F67FF),Color(0xFF03C7F9)),end=Offset(w,h)))
    }
}
private fun DrawScope.computer() {
    drawRoundRect(Color(0xFFB2BCCE),size=Size(160f,105f),cornerRadius=CornerRadius(8f))
    drawRoundRect(edge,Offset(1f,1f),Size(158f,103f),CornerRadius(7f))
    translate(5f,5f) { screen(150f,94f,4f) }
    drawRoundRect(edge,Offset(68f,1f),Size(24f,8f),CornerRadius(2f))
    drawRoundRect(Brush.verticalGradient(listOf(Color(0xFFEEF2F7),Color(0xFF8D95A3)),103f,110f),
        Offset(-11f,103f),Size(182f,7f),CornerRadius(4f))
}
private fun DrawScope.phone() {
    drawRoundRect(Color(0xFF98A1AE),size=Size(50f,102f),cornerRadius=CornerRadius(10f))
    drawRoundRect(edge,Offset(1f,1f),Size(48f,100f),CornerRadius(9f))
    translate(3.3f,3.3f) { screen(43.4f,95.4f,6f) }
    drawRoundRect(edge,Offset(18f,5.5f),Size(14f,4f),CornerRadius(2f))
}
@Composable
fun Equipment(modifier: Modifier, kind:String="welcome") {
    Canvas(modifier) {
        val hero=kind=="welcome"
        val fit=minOf(size.width/(if(hero) 324 else 190),size.height/(if(hero) 194 else 130))
        translate(center.x,center.y) {
            scale(fit,fit,pivot=Offset.Zero) {
                if (hero) {
                    for (i in 0..3) drawCircle(Color(0x152C86EB),66f+i*19,Offset.Zero,style=Stroke(1f))
                    translate(-97f,-56f) { computer() }
                    translate(58f,-37f) { phone() }
                    drawCircle(Color.White,19f,Offset(22f,12f))
                    val arrows=Path().apply {
                        moveTo(14f,8f);lineTo(30f,8f);moveTo(26f,4f);lineTo(30f,8f);lineTo(26f,12f)
                        moveTo(30f,16f);lineTo(14f,16f);moveTo(18f,12f);lineTo(14f,16f);lineTo(18f,20f)
                    }
                    drawPath(arrows,Blue,style=Stroke(2.1f,cap=StrokeCap.Round,join=StrokeJoin.Round))
                } else if(kind=="windows") translate(-80f,-55f){ computer() }
                else translate(-25f,-51f){ phone() }
            }
        }
    }
}
