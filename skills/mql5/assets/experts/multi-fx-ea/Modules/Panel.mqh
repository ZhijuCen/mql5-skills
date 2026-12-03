//+------------------------------------------------------------------+
//| Panel.mqh — interactive chart-object dashboard.                   |
//|                                                                   |
//| One row per symbol: price/spread, signal, trend, RSI, ATR, risk   |
//| conversion, planned SL/lots/risk, news, and a pattern histogram.  |
//|                                                                   |
//| UX:                                                               |
//|   * click a symbol cell -> open that symbol on a new chart;       |
//|   * [D]/[L] toggles dark/light theme;                             |
//|   * [-]/[+] collapses/expands the body;                           |
//|   * the NEWS cell carries the full event name as a tooltip.       |
//|                                                                   |
//| Objects are created once and updated in place; only a theme or    |
//| collapse change forces a rebuild of the affected labels.          |
//+------------------------------------------------------------------+
#ifndef __FXEA_PANEL_MQH__
#define __FXEA_PANEL_MQH__

#include "Common.mqh"

//+------------------------------------------------------------------+
//| One rendered row. The EA fills this; the panel only draws it.     |
//+------------------------------------------------------------------+
struct SPanelRow
  {
   string symbol;
   string bid;
   string ask;
   string spread;
   string signal;
   string trend;
   string rsi;
   string atr;
   string riskAtMin;
   string slPts;
   string lots;
   string riskMoney;
   string news;
   string newsTooltip;
   string patterns;
   color  signalColor;
  };

//+------------------------------------------------------------------+
//| CPanel.                                                           |
//+------------------------------------------------------------------+
class CPanel
  {
private:
   int      m_x;
   int      m_y;
   int      m_width;
   int      m_fontSize;
   string   m_prefix;
   int      m_rowsRendered;
   int      m_convRendered;
   bool     m_created;
   bool     m_dark;
   bool     m_collapsed;
   string   m_rowSymbols[];

   int      ColX(const int col) const;
   color    Bg() const;
   color    Border() const;
   color    Text() const;
   color    Muted() const;
   color    Accent() const;
   color    Good() const;
   color    Bad() const;
   color    Warn() const;
   color    Head() const;
   color    SignalColor(const color base, const string signal) const;

   void     SetLabel(const string suffix, const int x, const int y,
                     const string text, const color clr, const int fontSize,
                     const string tooltip = "");
   void     SetButton(const string suffix, const int x, const int y,
                      const int width, const int height, const string text,
                      const color bg, const color fg, const int fontSize,
                      const string tooltip = "");
   void     DeleteRows();
   void     DeleteConversions();
   void     DeleteHeaders();
   void     CreateBackground();

protected:
public:
            CPanel();
   bool     Create(const int x, const int y, const int width,
                   const int fontSize, const string prefix);
   void     Destroy();
   void     Render(SPanelRow &rows[], string &conversions[],
                   const string title, const string header);
   bool     HandleClick(const string objectName, string &openSymbol);
   bool     IsCreated() const { return(m_created); }
   bool     IsCollapsed() const { return(m_collapsed); }
  };

//+------------------------------------------------------------------+
//| Constructor.                                                      |
//+------------------------------------------------------------------+
CPanel::CPanel()
  {
   m_x = 12;
   m_y = 24;
   m_width = 1240;
   m_fontSize = 9;
   m_prefix = "MFX_PANEL_";
   m_rowsRendered = 0;
   m_convRendered = 0;
   m_created = false;
   m_dark = true;
   m_collapsed = false;
  }

//+------------------------------------------------------------------+
//| Theme palette.                                                    |
//+------------------------------------------------------------------+
color CPanel::Bg() const
  {
   return(m_dark ? C'20,22,28' : C'246,247,251');
  }

color CPanel::Border() const
  {
   return(m_dark ? C'55,62,78' : C'190,196,208');
  }

color CPanel::Text() const
  {
   return(m_dark ? C'235,238,245' : C'35,40,50');
  }

color CPanel::Muted() const
  {
   return(m_dark ? C'150,158,172' : C'95,104,120');
  }

color CPanel::Accent() const
  {
   return(m_dark ? C'125,190,255' : C'30,90,170');
  }

color CPanel::Good() const
  {
   return(m_dark ? C'90,210,130' : C'0,125,60');
  }

color CPanel::Bad() const
  {
   return(m_dark ? C'240,95,95' : C'180,40,40');
  }

color CPanel::Warn() const
  {
   return(m_dark ? C'240,170,60' : C'170,100,0');
  }

color CPanel::Head() const
  {
   return(m_dark ? C'120,135,160' : C'80,90,110');
  }

//+------------------------------------------------------------------+
//| Keep signal colors readable on both themes.                       |
//+------------------------------------------------------------------+
color CPanel::SignalColor(const color base, const string signal) const
  {
   if(m_dark)
      return(base);
   if(signal == "BUY" || signal == "LONG")
      return(C'0,125,60');
   if(signal == "SELL" || signal == "SHORT")
      return(C'180,40,40');
   return(Muted());
  }

//+------------------------------------------------------------------+
//| Fixed column x offsets (pixels, relative to the panel corner).    |
//+------------------------------------------------------------------+
int CPanel::ColX(const int col) const
  {
   switch(col)
     {
      case 0:  return(8);
      case 1:  return(78);
      case 2:  return(148);
      case 3:  return(218);
      case 4:  return(280);
      case 5:  return(348);
      case 6:  return(404);
      case 7:  return(448);
      case 8:  return(505);
      case 9:  return(640);
      case 10: return(700);
      case 11: return(758);
      case 12: return(838);
      default: return(8);
     }
  }

//+------------------------------------------------------------------+
//| Create (or reuse) one text label.                                 |
//+------------------------------------------------------------------+
void CPanel::SetLabel(const string suffix, const int x, const int y,
                      const string text, const color clr, const int fontSize,
                      const string tooltip)
  {
   string name = m_prefix + suffix;
   if(ObjectFind(0, name) < 0)
     {
      if(!ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0))
         return;
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
      ObjectSetString(0, name, OBJPROP_FONT, "Courier New");
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_SELECTED, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, name, OBJPROP_BACK, false);
      ObjectSetInteger(0, name, OBJPROP_ZORDER, 2);
     }

   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, m_x + x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, m_y + y);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, fontSize);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetString(0, name, OBJPROP_TOOLTIP,
                   (StringLen(tooltip) > 0 ? tooltip : "\n"));
  }

//+------------------------------------------------------------------+
//| Create (or reuse) one clickable button.                           |
//+------------------------------------------------------------------+
void CPanel::SetButton(const string suffix, const int x, const int y,
                       const int width, const int height, const string text,
                       const color bg, const color fg, const int fontSize,
                       const string tooltip)
  {
   string name = m_prefix + suffix;
   if(ObjectFind(0, name) < 0)
     {
      if(!ObjectCreate(0, name, OBJ_BUTTON, 0, 0, 0))
         return;
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_SELECTED, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, name, OBJPROP_BACK, false);
      ObjectSetInteger(0, name, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetString(0, name, OBJPROP_FONT, "Courier New");
      ObjectSetInteger(0, name, OBJPROP_ZORDER, 3);
     }

   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, m_x + x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, m_y + y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, width);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, height);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, fontSize);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, name, OBJPROP_COLOR, fg);
   ObjectSetInteger(0, name, OBJPROP_BORDER_COLOR, Border());
   ObjectSetInteger(0, name, OBJPROP_STATE, false);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetString(0, name, OBJPROP_TOOLTIP,
                   (StringLen(tooltip) > 0 ? tooltip : "\n"));
  }

//+------------------------------------------------------------------+
//| Create/refresh the panel background.                              |
//+------------------------------------------------------------------+
void CPanel::CreateBackground()
  {
   string name = m_prefix + "BG";
   if(ObjectFind(0, name) < 0)
     {
      if(!ObjectCreate(0, name, OBJ_RECTANGLE_LABEL, 0, 0, 0))
         return;
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_BACK, false);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_SELECTED, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, name, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
      ObjectSetInteger(0, name, OBJPROP_ZORDER, 0);
     }
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, m_x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, m_y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, m_width);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, Bg());
   ObjectSetInteger(0, name, OBJPROP_COLOR, Border());
  }

//+------------------------------------------------------------------+
//| Initialize the panel handle.                                      |
//+------------------------------------------------------------------+
bool CPanel::Create(const int x, const int y, const int width,
                    const int fontSize, const string prefix)
  {
   m_x        = x;
   m_y        = y;
   m_width    = MathMax(760, width);
   m_fontSize = MathMax(7, MathMin(12, fontSize));
   m_prefix   = (StringLen(prefix) > 0 ? prefix : "MFX_PANEL_");
   m_created  = true;

   CreateBackground();
   return(true);
  }

//+------------------------------------------------------------------+
//| Delete all row labels/buttons.                                    |
//+------------------------------------------------------------------+
void CPanel::DeleteRows()
  {
   string suffixes[14] =
     {
      "_SYM", "_BID", "_ASK", "_SPRD", "_SIG", "_TRD", "_RSI", "_ATR",
      "_RISKMIN", "_SLP", "_LOTS", "_RISK", "_NEWS", "_PAT"
     };
   for(int i = 0; i < m_rowsRendered; i++)
     {
      for(int s = 0; s < ArraySize(suffixes); s++)
        {
         string name = m_prefix + "R" + IntegerToString(i) + suffixes[s];
         if(ObjectFind(0, name) >= 0)
            ObjectDelete(0, name);
        }
     }
   m_rowsRendered = 0;
  }

//+------------------------------------------------------------------+
//| Delete conversion labels.                                         |
//+------------------------------------------------------------------+
void CPanel::DeleteConversions()
  {
   for(int i = 0; i < m_convRendered; i++)
     {
      string name = m_prefix + "CV" + IntegerToString(i);
      if(ObjectFind(0, name) >= 0)
         ObjectDelete(0, name);
     }
   m_convRendered = 0;
  }

//+------------------------------------------------------------------+
//| Delete column headers + conversion title.                         |
//+------------------------------------------------------------------+
void CPanel::DeleteHeaders()
  {
   for(int c = 0; c < 13; c++)
     {
      string name = m_prefix + "H" + IntegerToString(c);
      if(ObjectFind(0, name) >= 0)
         ObjectDelete(0, name);
     }
   string cvt = m_prefix + "CVT";
   if(ObjectFind(0, cvt) >= 0)
      ObjectDelete(0, cvt);
  }

//+------------------------------------------------------------------+
//| Render one complete frame.                                        |
//+------------------------------------------------------------------+
void CPanel::Render(SPanelRow &rows[], string &conversions[],
                    const string title, const string header)
  {
   if(!m_created)
      return;

   int rowCount  = ArraySize(rows);
   int convCount = ArraySize(conversions);

   const int titleY   = 7;
   const int headerY  = 26;
   const int colHeadY = 44;
   const int rowsY    = 62;
   const int rowH     = 36;
   int convTitleY     = rowsY + rowCount * rowH + 8;
   int convStartY     = convTitleY + 17;
   int height         = convStartY + convCount * 16 + 10;

   if(m_collapsed)
     {
      DeleteRows();
      DeleteConversions();
      DeleteHeaders();
      height = 52;
     }
   if(height < 52)
      height = 52;

   CreateBackground();
   ObjectSetInteger(0, m_prefix + "BG", OBJPROP_YSIZE, height);

   //--- title + account header + window buttons
   SetLabel("TITLE", 10, titleY, title, Accent(), m_fontSize + 1);
   SetLabel("HDR", 10, headerY, header, Muted(), m_fontSize - 1);
   SetButton("BTN_THEME", m_width - 74, 6, 28, 18,
             (m_dark ? "L" : "D"), Bg(), Muted(), m_fontSize - 1,
             "Toggle light/dark theme");
   SetButton("BTN_MIN", m_width - 42, 6, 28, 18,
             (m_collapsed ? "+" : "_"), Bg(), Muted(), m_fontSize - 1,
             (m_collapsed ? "Expand dashboard" : "Collapse dashboard"));

   if(m_collapsed)
     {
      ChartRedraw(0);
      return;
     }

   //--- column headers
   string heads[13] =
     {
      "SYMBOL", "BID", "ASK", "SPRD", "SIGNAL", "TREND", "RSI",
      "ATR p", "RISK@STEP", "SL p", "LOTS", "RISK", "NEWS"
     };
   for(int c = 0; c < 13; c++)
      SetLabel("H" + IntegerToString(c), ColX(c), colHeadY,
               heads[c], Head(), m_fontSize - 1);

   //--- rows
   if(rowCount != m_rowsRendered)
      DeleteRows();

   ArrayResize(m_rowSymbols, rowCount);
   for(int i = 0; i < rowCount; i++)
     {
      int y = rowsY + i * rowH;
      string base = "R" + IntegerToString(i);
      m_rowSymbols[i] = rows[i].symbol;

      //--- clickable symbol cell opens a new chart
      SetButton(base + "_SYM", ColX(0) - 2, y - 1, 66, 18,
                rows[i].symbol, Bg(), Text(), m_fontSize,
                "Open " + rows[i].symbol + " chart");

      SetLabel(base + "_BID",  ColX(1), y, rows[i].bid, Muted(), m_fontSize);
      SetLabel(base + "_ASK",  ColX(2), y, rows[i].ask, Muted(), m_fontSize);
      SetLabel(base + "_SPRD", ColX(3), y, rows[i].spread, Muted(), m_fontSize);
      SetLabel(base + "_SIG",  ColX(4), y, rows[i].signal,
               SignalColor(rows[i].signalColor, rows[i].signal), m_fontSize);
      SetLabel(base + "_TRD",  ColX(5), y, rows[i].trend,
               (rows[i].trend == "UP" ? Good() :
                (rows[i].trend == "DOWN" ? Bad() : Muted())), m_fontSize);
      SetLabel(base + "_RSI",  ColX(6), y, rows[i].rsi, Muted(), m_fontSize);
      SetLabel(base + "_ATR",  ColX(7), y, rows[i].atr, Muted(), m_fontSize);
      SetLabel(base + "_RISKMIN", ColX(8), y, rows[i].riskAtMin,
               Accent(), m_fontSize);
      SetLabel(base + "_SLP",  ColX(9), y, rows[i].slPts, Accent(), m_fontSize);
      SetLabel(base + "_LOTS", ColX(10), y, rows[i].lots, Text(), m_fontSize);
      SetLabel(base + "_RISK", ColX(11), y, rows[i].riskMoney,
               Text(), m_fontSize);
      SetLabel(base + "_NEWS", ColX(12), y, rows[i].news,
               (StringFind(rows[i].news, "BLOCK") == 0 ? Warn() : Muted()),
               m_fontSize, rows[i].newsTooltip);
      SetLabel(base + "_PAT",  78, y + 18, rows[i].patterns,
               Muted(), m_fontSize - 1);
     }
   m_rowsRendered = rowCount;

   //--- conversion footer
   if(convCount != m_convRendered)
      DeleteConversions();

   SetLabel("CVT", 10, convTitleY,
            "FX CONVERSION — same snapshot bid/ask", Head(),
            m_fontSize - 1);
   for(int i = 0; i < convCount; i++)
      SetLabel("CV" + IntegerToString(i), 18, convStartY + i * 16,
               conversions[i], Muted(), m_fontSize - 1);
   m_convRendered = convCount;

   ChartRedraw(0);
  }

//+------------------------------------------------------------------+
//| Handle a click on a panel object.                                 |
//| Returns true when the panel consumed the event.                   |
//+------------------------------------------------------------------+
bool CPanel::HandleClick(const string objectName, string &openSymbol)
  {
   openSymbol = "";
   if(!m_created || StringFind(objectName, m_prefix) != 0)
      return(false);

   if(objectName == m_prefix + "BTN_THEME")
     {
      m_dark = !m_dark;
      return(true);
     }
   if(objectName == m_prefix + "BTN_MIN")
     {
      m_collapsed = !m_collapsed;
      return(true);
     }

   //--- R<idx>_SYM -> open that symbol on a new chart
   string rowPrefix = m_prefix + "R";
   string suffix = "_SYM";
   if(StringFind(objectName, rowPrefix) == 0 &&
      StringFind(objectName, suffix) == StringLen(objectName) - StringLen(suffix))
     {
      int start = StringLen(rowPrefix);
      int len = StringLen(objectName) - start - StringLen(suffix);
      int idx = (int)StringToInteger(StringSubstr(objectName, start, len));
      if(idx >= 0 && idx < ArraySize(m_rowSymbols))
        {
         openSymbol = m_rowSymbols[idx];
         return(StringLen(openSymbol) > 0);
        }
     }
   return(false);
  }

//+------------------------------------------------------------------+
//| Remove every object owned by the panel.                           |
//+------------------------------------------------------------------+
void CPanel::Destroy()
  {
   if(StringLen(m_prefix) > 0)
      ObjectsDeleteAll(0, m_prefix);
   m_created = false;
   m_rowsRendered = 0;
   m_convRendered = 0;
   ChartRedraw(0);
  }

#endif // __FXEA_PANEL_MQH__
