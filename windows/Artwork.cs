using System;
using System.Windows;
using System.Windows.Media;

namespace Zhidi {
static class Artwork {
    static Color Ink(string s) { return (Color)ColorConverter.ConvertFromString("#" + s); }
    static SolidColorBrush Paint(string s) { return new SolidColorBrush(Ink(s)); }
    static LinearGradientBrush Fade(double angle, params string[] colors) {
        var result = new LinearGradientBrush(Ink(colors[0]), Ink(colors[colors.Length - 1]), angle);
        for (int i = 1; i < colors.Length - 1; i++)
            result.GradientStops.Add(new GradientStop(Ink(colors[i]), (double)i / (colors.Length - 1)));
        return result;
    }
    static void Shape(DrawingContext c, Brush fill, string data) {
        c.DrawGeometry(fill, null, Geometry.Parse(data));
    }
    static void Shadow(DrawingContext c, double x, double y, double w, double h, string tone = "50344866") {
        c.DrawEllipse(new RadialGradientBrush(Ink(tone), Ink("00344866")), null, new Point(x,y), w,h);
    }
    static DrawingImage Image(double w, double h, Action<DrawingContext> render) {
        var drawing = new DrawingGroup();
        using (var c = drawing.Open()) {
            c.DrawRectangle(Brushes.Transparent, null, new Rect(0,0,w,h));
            render(c);
        }
        var img = new DrawingImage(drawing);
        img.Freeze();
        return img;
    }
    static void Wallpaper(DrawingContext c, Rect frame, double radius, bool warm) {
        c.PushClip(new RectangleGeometry(frame, radius,radius));
        c.PushTransform(new TranslateTransform(frame.X,frame.Y));
        c.PushTransform(new ScaleTransform(frame.Width / 200, frame.Height / 124));
        c.DrawRectangle(warm ? Fade(120,"FDDCAA","FF9A83","C26092") : Fade(68,"BCF5FF","58C3FF","287CEA"),null,
                        new Rect(0,0,200,124));
        Shape(c, warm ? Fade(10,"FFF0D8","FF5739","F8B39F") : Fade(15,"BDF5FF","1C8EFC","D9F6FF"),
              "M-5,103 C59,111 86,13 146,-9 L217,-21 L213,145 L-9,157 Z");
        Shape(c, warm ? Fade(44,"F7BD97","DF3162","FFAB5D") : Fade(25,"42D7EE","0161DB","68DDF8"),
              "M-3,89 C74,137 107,-1 212,12 L210,135 L-10,132 Z");
        Shape(c, warm ? Fade(10,"FB7B50","771B84","EB4D66") : Fade(18,"1755DF","082997","2471F0"),
              "M-10,68 C44,63 80,153 206,10 L208,129 L-4,133 Z");
        Shape(c, warm ? Fade(50,"B92B6A","FF96AB","F36370") : Fade(53,"06299F","6871FA","0EBDF5"),
              "M-8,98 C50,92 121,151 220,43 L220,135 L-8,135 Z");
        c.Pop(); c.Pop(); c.Pop();
    }
    static void Laptop(DrawingContext c) {
        Shadow(c,120,151,127,8);
        c.DrawRoundedRectangle(Fade(15,"9FA7B6","F2F5FB","828B99"), null,new Rect(14,4,212,141),10,10);
        c.DrawRoundedRectangle(Paint("141824"),null,new Rect(15.5,5.5,209,139),9,9);
        Wallpaper(c,new Rect(20,10,200,128),5,false);
        c.DrawRoundedRectangle(Paint("141824"),null,new Rect(105,6,30,10),3,3);
        c.DrawEllipse(Paint("354363"),null,new Point(120,11),1.5,1.5);
        Shape(c,Fade(90,"EFF2F8","ACB4C1","838C9D"),
              "M0,143 L240,143 C240,151 231,152 224,152 L16,152 C5,152 0,149 0,143 Z");
        Shape(c,Fade(0,"ACB3BE","E0E5EC","929AA7"),"M101,143 L139,143 Q138,148 134,148 L106,148 Q101,148 101,143Z");
    }
    static void Mobile(DrawingContext c, bool tablet) {
        double w = tablet ? 123 : 76;
        double r = tablet ? 11 : 15;
        double bezel = tablet ? 7.5 : 4;
        Shadow(c,w/2,153,w*.78,8);
        c.DrawRoundedRectangle(Fade(12,"6B778D","FFFFFF","8794A7","D8E2F3","616979"),null,new Rect(0,0,w,153),r,r);
        c.DrawRoundedRectangle(Paint("131722"),null,new Rect(1.5,1.5,w-3,150),r-1,r-1);
        Wallpaper(c,new Rect(bezel,bezel,w-2*bezel,153-2*bezel),r-3,tablet);
        if (!tablet) {
            c.DrawRoundedRectangle(Paint("0B1020"),null,new Rect(26,7.5,24,6.8),3.4,3.4);
            c.DrawEllipse(Paint("203055"),null,new Point(46,10.9),1.4,1.4);
        }
        c.DrawRoundedRectangle(Paint("CAFFFFFF"),null,new Rect(w/2-12,145,24,1.7),1,1);
    }
    public static DrawingImage Device(string kind) {
        return Image(254,178,c => {
            if (kind=="pc") {
                c.PushTransform(new TranslateTransform(7,10));
                Laptop(c);
            } else {
                bool tablet = kind=="tablet";
                c.PushTransform(new TranslateTransform(tablet ? 66 : 89,9));
                Mobile(c,tablet);
            }
            c.Pop();
        });
    }
    public static DrawingImage Welcome() {
        return Image(600,280,c => {
            c.PushClip(new RectangleGeometry(new Rect(0,0,600,280)));
            c.DrawEllipse(new RadialGradientBrush(Ink("A6DCEEFF"),Ink("00E5EFFF")),null,new Point(300,142),296,142);
            for (int i=0;i<4;i++) {
                double r = 99 + i*33;
                var blue = Fade(87,"003472ED","2563A8FA","3463A8FA","1766A6EE","003472ED");
                blue.MappingMode=BrushMappingMode.Absolute;
                blue.StartPoint=new Point(300,1);
                blue.EndPoint=new Point(300,275);
                c.DrawEllipse(null,new Pen(blue,1.15),new Point(300,143),r,r);
            }
            Shadow(c,294,226,165,19,"34344B71");
            c.PushTransform(new TranslateTransform(161,65));
            c.PushTransform(new ScaleTransform(1.05,1.05));
            Laptop(c);
            c.Pop(); c.Pop();
            c.PushTransform(new TranslateTransform(364,98));
            c.PushTransform(new ScaleTransform(.87,.87));
            Mobile(c,false);
            c.Pop(); c.Pop();
            Shadow(c,326,175,45,29,"5B07357D");
            c.DrawEllipse(Fade(110,"FEFFFFFF","EBEBF7FF"),new Pen(Paint("FFFFFF"),1.4),new Point(326,156),26,26);
            var arrow = new Pen(Fade(90,"299AFF","005DE5"),3.1) {StartLineCap=PenLineCap.Round,
                EndLineCap=PenLineCap.Round,LineJoin=PenLineJoin.Round};
            c.DrawGeometry(null,arrow,Geometry.Parse("M314,150 H338 M332,144 L338,150 L332,156 M338,162 H314 M320,156 L314,162 L320,168"));
            c.Pop();
        });
    }
    public static DrawingImage Logo() {
        return Image(64,64,c => {
            c.DrawRoundedRectangle(Fade(70,"63CBFF","117EFF","0054D9"),null,new Rect(1,1,62,62),15,15);
            Shape(c,Paint("FFFFFF"),"M12,29 Q10,27 15,26 L49,14 Q53,13 51,18 L39,51 Q38,54 35,50 L28,37 L42,22 L25,34 Z");
            Shape(c,Paint("CBE4FF"),"M25,39 L25,47 L30,42 Z");
        });
    }
}
}
