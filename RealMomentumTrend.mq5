//+------------------------------------------------------------------+
//|                                      RSI_MA_Simple_EA.mq5        |
//|                        Copyright 2024, Professional Algo Trading |
//|                                             https://www.mql5.com |
//+------------------------------------------------------------------+
#property copyright "Copyright 2024, Professional Algo Trading"
#property link      "https://www.mql5.com"
#property version   "2.00"
#property description "Simple RSI + Moving Averages Strategy"
#property description "Aggressive entry with single SL/TP"

#include <Trade\Trade.mqh>
#include <Trade\PositionInfo.mqh>
#include <Trade\AccountInfo.mqh>

//--- Enumeration for trading direction
enum ENUM_TRADE_DIRECTION
{
   TRADE_BOTH = 0,      // Both Buy and Sell
   TRADE_BUY_ONLY = 1,  // Buy Only
   TRADE_SELL_ONLY = 2  // Sell Only
};

//--- Enumeration for MA method
enum ENUM_MA_METHOD_CUSTOM
{
   MA_SMA = 0,   // Simple Moving Average
   MA_EMA = 1,   // Exponential Moving Average
   MA_SMMA = 2,  // Smoothed Moving Average
   MA_LWMA = 3   // Linear Weighted Moving Average
};

//+------------------------------------------------------------------+
//|                      INPUT PARAMETERS                             |
//+------------------------------------------------------------------+

input group "========== STRATEGY SETTINGS =========="
input ENUM_TIMEFRAMES       inp_timeframe            = PERIOD_H1;          // Trading Timeframe
input ENUM_TRADE_DIRECTION  inp_trade_direction      = TRADE_BOTH;         // Trading Direction

input group "========== MOVING AVERAGES =========="
input ENUM_MA_METHOD_CUSTOM inp_ma_method            = MA_EMA;             // MA Method
input int                   inp_ma_fast              = 20;                 // Fast MA Period
input int                   inp_ma_slow              = 50;                 // Slow MA Period
input int                   inp_ma_filter            = 200;                // Trend Filter MA Period
input bool                  inp_use_ma_filter        = true;               // Use MA200 Trend Filter

input group "========== RSI SETTINGS =========="
input int                   inp_rsi_period           = 14;                 // RSI Period
input double                inp_rsi_buy_min          = 50.0;               // RSI Buy Min Level
input double                inp_rsi_buy_max          = 70.0;               // RSI Buy Max Level
input double                inp_rsi_sell_min         = 30.0;               // RSI Sell Min Level
input double                inp_rsi_sell_max         = 50.0;               // RSI Sell Max Level
input double                inp_rsi_extreme_high     = 80.0;               // RSI Extreme Overbought (No Trade)
input double                inp_rsi_extreme_low      = 20.0;               // RSI Extreme Oversold (No Trade)

input group "========== RISK MANAGEMENT =========="
input double                inp_lot_size             = 0.1;                // Lot Size
input double                inp_stop_loss_points     = 100;                // Stop Loss (Points)
input double                inp_take_profit_points   = 200;                // Take Profit (Points)
input int                   inp_atr_period           = 14;                 // ATR Period (for filters)

input group "========== VOLATILITY FILTER =========="
input bool                  inp_use_volatility_filter = true;              // Use Volatility Filter
input double                inp_max_atr_multiplier   = 2.0;                // Max ATR (x Average) - No Trade
input int                   inp_atr_avg_period       = 20;                 // ATR Average Period

input group "========== ADVANCED SETTINGS =========="
input int                   inp_magic_number         = 456789;             // Magic Number
input string                inp_trade_comment        = "RSI_MA_Simple";    // Trade Comment
input int                   inp_slippage              = 10;                // Slippage (points)
input bool                  inp_close_opposite       = true;               // Close Opposite Position
input double                inp_max_daily_drawdown   = 5.0;                // Max Daily Drawdown (%)

input group "========== TIME FILTER =========="
input bool                  inp_use_time_filter      = false;              // Use Time Filter
input int                   inp_start_hour           = 8;                  // Trading Start Hour (0-23)
input int                   inp_end_hour             = 18;                 // Trading End Hour (0-23)

//+------------------------------------------------------------------+
//|                      GLOBAL VARIABLES                             |
//+------------------------------------------------------------------+

CTrade trade;
CPositionInfo position;
CAccountInfo account;

//--- Indicator handles
int handle_ma_fast = INVALID_HANDLE;
int handle_ma_slow = INVALID_HANDLE;
int handle_ma_filter = INVALID_HANDLE;
int handle_rsi = INVALID_HANDLE;
int handle_atr = INVALID_HANDLE;

//--- Signal tracking
bool last_crossover_was_bullish = false;
bool last_crossover_was_bearish = false;
datetime last_crossover_time = 0;

//--- Daily tracking
double daily_start_balance = 0;
datetime last_daily_reset = 0;
bool trading_allowed = true;

//--- Performance optimization
datetime last_bar_time = 0;

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   //--- Set trade parameters
   trade.SetExpertMagicNumber(inp_magic_number);
   trade.SetDeviationInPoints(inp_slippage);
   trade.SetTypeFilling(ORDER_FILLING_FOK);
   trade.SetAsyncMode(false);
   
   //--- Input validation
   if(inp_ma_fast <= 0 || inp_ma_slow <= 0 || inp_ma_filter <= 0)
   {
      Print("❌ ERROR: MA periods must be positive!");
      return(INIT_PARAMETERS_INCORRECT);
   }
   
   if(inp_ma_fast >= inp_ma_slow)
   {
      Print("❌ ERROR: Fast MA must be less than Slow MA!");
      return(INIT_PARAMETERS_INCORRECT);
   }
   
   if(inp_rsi_period <= 0)
   {
      Print("❌ ERROR: RSI period must be positive!");
      return(INIT_PARAMETERS_INCORRECT);
   }
   
   if(inp_atr_period <= 0)
   {
      Print("❌ ERROR: ATR period must be positive!");
      return(INIT_PARAMETERS_INCORRECT);
   }
   
   //--- Convert custom enum to native ENUM_MA_METHOD
   ENUM_MA_METHOD ma_method = MODE_SMA;
   switch(inp_ma_method)
   {
      case MA_SMA:  ma_method = MODE_SMA; break;
      case MA_EMA:  ma_method = MODE_EMA; break;
      case MA_SMMA: ma_method = MODE_SMMA; break;
      case MA_LWMA: ma_method = MODE_LWMA; break;
   }
   
   //--- Initialize indicators
   handle_ma_fast = iMA(_Symbol, inp_timeframe, inp_ma_fast, 0, ma_method, PRICE_CLOSE);
   handle_ma_slow = iMA(_Symbol, inp_timeframe, inp_ma_slow, 0, ma_method, PRICE_CLOSE);
   handle_ma_filter = iMA(_Symbol, inp_timeframe, inp_ma_filter, 0, ma_method, PRICE_CLOSE);
   handle_rsi = iRSI(_Symbol, inp_timeframe, inp_rsi_period, PRICE_CLOSE);
   handle_atr = iATR(_Symbol, inp_timeframe, inp_atr_period);
   
   //--- Check indicator handles
   if(handle_ma_fast == INVALID_HANDLE || handle_ma_slow == INVALID_HANDLE || 
      handle_ma_filter == INVALID_HANDLE || handle_rsi == INVALID_HANDLE || 
      handle_atr == INVALID_HANDLE)
   {
      Print("❌ ERROR: Failed to create indicator handles!");
      return(INIT_FAILED);
   }
   
   //--- Initialize daily tracking
   daily_start_balance = account.Balance();
   last_daily_reset = TimeCurrent();
   
   //--- Print initialization info
   PrintInitInfo();
   
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   //--- Release indicator handles
   if(handle_ma_fast != INVALID_HANDLE) IndicatorRelease(handle_ma_fast);
   if(handle_ma_slow != INVALID_HANDLE) IndicatorRelease(handle_ma_slow);
   if(handle_ma_filter != INVALID_HANDLE) IndicatorRelease(handle_ma_filter);
   if(handle_rsi != INVALID_HANDLE) IndicatorRelease(handle_rsi);
   if(handle_atr != INVALID_HANDLE) IndicatorRelease(handle_atr);
   
   Comment("");
   Print("✅ EA Deinitialized. Reason: ", reason);
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   //--- Check for new bar
   datetime current_bar_time = iTime(_Symbol, inp_timeframe, 0);
   bool new_bar = (current_bar_time != last_bar_time);
   
   if(!new_bar)
      return;
   
   last_bar_time = current_bar_time;
   
   //--- Daily reset check
   CheckDailyReset();
   
   //--- Check if trading is allowed
   if(!trading_allowed)
   {
      Comment("⚠️ Trading suspended - Daily drawdown limit reached");
      return;
   }
   
   //--- Time filter check
   if(inp_use_time_filter && !IsWithinTradingHours())
   {
      Comment("⏰ Outside trading hours");
      return;
   }
   
   //--- Get indicator values
   double ma_fast[], ma_slow[], ma_filter[], rsi[], atr[];
   
   if(!GetIndicatorValues(ma_fast, ma_slow, ma_filter, rsi, atr))
      return;
   
   //--- Volatility filter
   if(inp_use_volatility_filter && !PassesVolatilityFilter(atr))
   {
      Comment("⚠️ Excessive volatility - No trading");
      return;
   }
   
   //--- Check for MA crossover signals
   CheckMACrossover(ma_fast, ma_slow);
   
   //--- Analyze trading setup
   AnalyzeAndExecute(ma_fast, ma_slow, ma_filter, rsi, atr);
   
   //--- Update display
   UpdateDisplay(ma_fast, ma_slow, ma_filter, rsi, atr);
}

//+------------------------------------------------------------------+
//| Get all indicator values                                         |
//+------------------------------------------------------------------+
bool GetIndicatorValues(double &ma_fast[], double &ma_slow[], double &ma_filter[], 
                        double &rsi[], double &atr[])
{
   ArraySetAsSeries(ma_fast, true);
   ArraySetAsSeries(ma_slow, true);
   ArraySetAsSeries(ma_filter, true);
   ArraySetAsSeries(rsi, true);
   ArraySetAsSeries(atr, true);
   
   if(CopyBuffer(handle_ma_fast, 0, 0, 3, ma_fast) <= 0) return false;
   if(CopyBuffer(handle_ma_slow, 0, 0, 3, ma_slow) <= 0) return false;
   if(CopyBuffer(handle_ma_filter, 0, 0, 3, ma_filter) <= 0) return false;
   if(CopyBuffer(handle_rsi, 0, 0, 3, rsi) <= 0) return false;
   if(CopyBuffer(handle_atr, 0, 0, inp_atr_avg_period + 5, atr) <= 0) return false;
   
   return true;
}

//+------------------------------------------------------------------+
//| Check for MA crossover                                           |
//+------------------------------------------------------------------+
void CheckMACrossover(const double &ma_fast[], const double &ma_slow[])
{
   //--- Detect crossover on closed bar [1]
   bool bullish_cross = (ma_fast[2] <= ma_slow[2] && ma_fast[1] > ma_slow[1]);
   bool bearish_cross = (ma_fast[2] >= ma_slow[2] && ma_fast[1] < ma_slow[1]);
   
   datetime bar1_time = iTime(_Symbol, inp_timeframe, 1);
   
   if(bullish_cross && bar1_time != last_crossover_time)
   {
      last_crossover_was_bullish = true;
      last_crossover_was_bearish = false;
      last_crossover_time = bar1_time;
      
      Print("🔵 BULLISH MA CROSSOVER detected at ", TimeToString(bar1_time));
   }
   else if(bearish_cross && bar1_time != last_crossover_time)
   {
      last_crossover_was_bearish = true;
      last_crossover_was_bullish = false;
      last_crossover_time = bar1_time;
      
      Print("🔴 BEARISH MA CROSSOVER detected at ", TimeToString(bar1_time));
   }
}

//+------------------------------------------------------------------+
//| Analyze setup and execute trades                                 |
//+------------------------------------------------------------------+
void AnalyzeAndExecute(const double &ma_fast[], const double &ma_slow[], 
                       const double &ma_filter[], const double &rsi[], const double &atr[])
{
   //--- Get current price
   double close = iClose(_Symbol, inp_timeframe, 1);
   
   //--- Check RSI extreme zones (no trading)
   if(rsi[1] > inp_rsi_extreme_high || rsi[1] < inp_rsi_extreme_low)
   {
      return;
   }
   
   //--- BUY SETUP (Aggressive mode - enter immediately after crossover)
   if(last_crossover_was_bullish && inp_trade_direction != TRADE_SELL_ONLY)
   {
      bool trend_filter_ok = true;
      if(inp_use_ma_filter)
         trend_filter_ok = (close > ma_filter[1]);
      
      bool rsi_ok = (rsi[1] > inp_rsi_buy_min && rsi[1] < inp_rsi_buy_max);
      
      if(trend_filter_ok && rsi_ok && !HasPosition(POSITION_TYPE_BUY))
      {
         if(inp_close_opposite)
            ClosePositionByType(POSITION_TYPE_SELL);
         
         OpenBuyPosition();
         last_crossover_was_bullish = false; // Reset to avoid multiple entries
      }
   }
   
   //--- SELL SETUP (Aggressive mode - enter immediately after crossover)
   if(last_crossover_was_bearish && inp_trade_direction != TRADE_BUY_ONLY)
   {
      bool trend_filter_ok = true;
      if(inp_use_ma_filter)
         trend_filter_ok = (close < ma_filter[1]);
      
      bool rsi_ok = (rsi[1] > inp_rsi_sell_min && rsi[1] < inp_rsi_sell_max);
      
      if(trend_filter_ok && rsi_ok && !HasPosition(POSITION_TYPE_SELL))
      {
         if(inp_close_opposite)
            ClosePositionByType(POSITION_TYPE_BUY);
         
         OpenSellPosition();
         last_crossover_was_bearish = false; // Reset to avoid multiple entries
      }
   }
}

//+------------------------------------------------------------------+
//| Open Buy Position                                                |
//+------------------------------------------------------------------+
void OpenBuyPosition()
{
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   
   //--- Calculate SL and TP based on points
   double sl = NormalizeDouble(ask - inp_stop_loss_points * point, digits);
   double tp = NormalizeDouble(ask + inp_take_profit_points * point, digits);
   
   //--- Normalize lot size
   double lot = NormalizeLot(inp_lot_size);
   
   if(lot <= 0)
   {
      Print("❌ Lot size is zero or invalid!");
      return;
   }
   
   //--- Open position
   if(trade.Buy(lot, _Symbol, ask, sl, tp, inp_trade_comment))
   {
      Print("✅ BUY Position Opened");
      Print("   Ticket: ", trade.ResultOrder());
      Print("   Price: ", ask);
      Print("   Lot: ", lot);
      Print("   SL: ", sl, " (", inp_stop_loss_points, " points)");
      Print("   TP: ", tp, " (", inp_take_profit_points, " points)");
   }
   else
   {
      Print("❌ Failed to open BUY. Error: ", GetLastError());
      Print("   RetCode: ", trade.ResultRetcode(), " - ", trade.ResultRetcodeDescription());
   }
}

//+------------------------------------------------------------------+
//| Open Sell Position                                               |
//+------------------------------------------------------------------+
void OpenSellPosition()
{
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   
   //--- Calculate SL and TP based on points
   double sl = NormalizeDouble(bid + inp_stop_loss_points * point, digits);
   double tp = NormalizeDouble(bid - inp_take_profit_points * point, digits);
   
   //--- Normalize lot size
   double lot = NormalizeLot(inp_lot_size);
   
   if(lot <= 0)
   {
      Print("❌ Lot size is zero or invalid!");
      return;
   }
   
   //--- Open position
   if(trade.Sell(lot, _Symbol, bid, sl, tp, inp_trade_comment))
   {
      Print("✅ SELL Position Opened");
      Print("   Ticket: ", trade.ResultOrder());
      Print("   Price: ", bid);
      Print("   Lot: ", lot);
      Print("   SL: ", sl, " (", inp_stop_loss_points, " points)");
      Print("   TP: ", tp, " (", inp_take_profit_points, " points)");
   }
   else
   {
      Print("❌ Failed to open SELL. Error: ", GetLastError());
      Print("   RetCode: ", trade.ResultRetcode(), " - ", trade.ResultRetcodeDescription());
   }
}

//+------------------------------------------------------------------+
//| Normalize lot size                                               |
//+------------------------------------------------------------------+
double NormalizeLot(double lot)
{
   double min_lot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double max_lot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double lot_step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   
   lot = MathMax(lot, min_lot);
   lot = MathMin(lot, max_lot);
   lot = NormalizeDouble(MathRound(lot / lot_step) * lot_step, 2);
   
   return lot;
}

//+------------------------------------------------------------------+
//| Check if position exists                                         |
//+------------------------------------------------------------------+
bool HasPosition(ENUM_POSITION_TYPE pos_type)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(position.SelectByIndex(i))
      {
         if(position.Symbol() == _Symbol && 
            position.Magic() == inp_magic_number &&
            position.PositionType() == pos_type)
            return true;
      }
   }
   return false;
}

//+------------------------------------------------------------------+
//| Close position by type                                           |
//+------------------------------------------------------------------+
void ClosePositionByType(ENUM_POSITION_TYPE pos_type)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(position.SelectByIndex(i))
      {
         if(position.Symbol() == _Symbol && 
            position.Magic() == inp_magic_number &&
            position.PositionType() == pos_type)
         {
            trade.PositionClose(position.Ticket());
            Print("🔄 Closed opposite ", (pos_type == POSITION_TYPE_BUY ? "BUY" : "SELL"), " position");
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Volatility filter                                                |
//+------------------------------------------------------------------+
bool PassesVolatilityFilter(const double &atr[])
{
   if(!inp_use_volatility_filter)
      return true;
   
   //--- Calculate average ATR
   double atr_sum = 0;
   for(int i = 1; i <= inp_atr_avg_period; i++)
      atr_sum += atr[i];
   
   double atr_avg = atr_sum / inp_atr_avg_period;
   
   //--- Check if current ATR is too high
   if(atr[1] > atr_avg * inp_max_atr_multiplier)
   {
      Print("⚠️ Volatility too high: ATR=", NormalizeDouble(atr[1], 5), 
            " vs Avg=", NormalizeDouble(atr_avg, 5));
      return false;
   }
   
   return true;
}

//+------------------------------------------------------------------+
//| Time filter                                                       |
//+------------------------------------------------------------------+
bool IsWithinTradingHours()
{
   if(!inp_use_time_filter)
      return true;
   
   MqlDateTime time_struct;
   TimeToStruct(TimeCurrent(), time_struct);
   
   int current_hour = time_struct.hour;
   
   if(inp_end_hour > inp_start_hour)
      return (current_hour >= inp_start_hour && current_hour < inp_end_hour);
   else
      return (current_hour >= inp_start_hour || current_hour < inp_end_hour);
}

//+------------------------------------------------------------------+
//| Daily reset                                                       |
//+------------------------------------------------------------------+
void CheckDailyReset()
{
   MqlDateTime current_struct, last_reset_struct;
   TimeToStruct(TimeCurrent(), current_struct);
   TimeToStruct(last_daily_reset, last_reset_struct);
   
   if(current_struct.day != last_reset_struct.day)
   {
      Print("📅 New trading day - Reset statistics");
      daily_start_balance = account.Balance();
      last_daily_reset = TimeCurrent();
      trading_allowed = true;
   }
   
   //--- Check daily drawdown
   double current_equity = account.Equity();
   double daily_drawdown_pct = ((daily_start_balance - current_equity) / daily_start_balance) * 100.0;
   
   if(daily_drawdown_pct >= inp_max_daily_drawdown && trading_allowed)
   {
      Print("⛔ Daily drawdown limit reached: ", NormalizeDouble(daily_drawdown_pct, 2), "%");
      trading_allowed = false;
      CloseAllPositions();
   }
}

//+------------------------------------------------------------------+
//| Close all positions                                              |
//+------------------------------------------------------------------+
void CloseAllPositions()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(position.SelectByIndex(i))
      {
         if(position.Symbol() == _Symbol && position.Magic() == inp_magic_number)
            trade.PositionClose(position.Ticket());
      }
   }
}

//+------------------------------------------------------------------+
//| Display information                                              |
//+------------------------------------------------------------------+
void UpdateDisplay(const double &ma_fast[], const double &ma_slow[], 
                   const double &ma_filter[], const double &rsi[], const double &atr[])
{
   string info = "";
   info += "╔════════════════════════════════════════╗\n";
   info += "║   RSI + MA SIMPLE STRATEGY            ║\n";
   info += "╠════════════════════════════════════════╣\n";
   info += StringFormat("║ Timeframe: %-27s ║\n", EnumToString(inp_timeframe));
   info += StringFormat("║ Direction: %-27s ║\n", GetTradeDirectionText());
   info += "╠════════════════════════════════════════╣\n";
   info += StringFormat("║ RSI(14): %6.2f                        ║\n", rsi[1]);
   info += StringFormat("║ Fast MA: %8.5f                    ║\n", ma_fast[1]);
   info += StringFormat("║ Slow MA: %8.5f                    ║\n", ma_slow[1]);
   info += StringFormat("║ Filter MA: %8.5f                  ║\n", ma_filter[1]);
   info += StringFormat("║ ATR: %8.5f                        ║\n", atr[1]);
   info += "╠════════════════════════════════════════╣\n";
   
   string trend = "NEUTRAL";
   if(ma_fast[1] > ma_slow[1]) trend = "BULLISH 🟢";
   else if(ma_fast[1] < ma_slow[1]) trend = "BEARISH 🔴";
   
   info += StringFormat("║ Trend: %-31s ║\n", trend);
   info += StringFormat("║ Positions: %-27d ║\n", PositionsTotal());
   info += StringFormat("║ Balance: $%-27.2f ║\n", account.Balance());
   info += StringFormat("║ Equity: $%-28.2f ║\n", account.Equity());
   
   double profit = account.Equity() - daily_start_balance;
   info += StringFormat("║ Daily P/L: $%-24.2f ║\n", profit);
   
   info += "╚════════════════════════════════════════╝";
   
   Comment(info);
}

//+------------------------------------------------------------------+
//| Print initialization info                                        |
//+------------------------------------------------------------------+
void PrintInitInfo()
{
   Print("╔════════════════════════════════════════════════════════╗");
   Print("║      RSI + MA SIMPLE STRATEGY EA v2.0                  ║");
   Print("╠════════════════════════════════════════════════════════╣");
   Print("║ 📊 SETTINGS:");
   Print("║   Timeframe: ", EnumToString(inp_timeframe));
   Print("║   Direction: ", GetTradeDirectionText());
   Print("║   Entry Mode: AGGRESSIVE (Immediate)");
   Print("║");
   Print("║ 📈 INDICATORS:");
   Print("║   MA Method: ", GetMAMethodText());
   Print("║   Fast MA: ", inp_ma_fast);
   Print("║   Slow MA: ", inp_ma_slow);
   Print("║   Filter MA: ", inp_ma_filter);
   Print("║   RSI Period: ", inp_rsi_period);
   Print("║   ATR Period: ", inp_atr_period);
   Print("║");
   Print("║ 💰 RISK MANAGEMENT:");
   Print("║   Lot Size: ", inp_lot_size);
   Print("║   Stop Loss: ", inp_stop_loss_points, " points");
   Print("║   Take Profit: ", inp_take_profit_points, " points");
   Print("║");
   Print("║ 🛡️ FILTERS:");
   Print("║   MA200 Filter: ", inp_use_ma_filter ? "ON" : "OFF");
   Print("║   Volatility Filter: ", inp_use_volatility_filter ? "ON" : "OFF");
   Print("║   Time Filter: ", inp_use_time_filter ? "ON" : "OFF");
   Print("╚════════════════════════════════════════════════════════╝");
}

//+------------------------------------------------------------------+
//| Get trade direction text                                         |
//+------------------------------------------------------------------+
string GetTradeDirectionText()
{
   switch(inp_trade_direction)
   {
      case TRADE_BOTH: return "Both Buy & Sell";
      case TRADE_BUY_ONLY: return "Buy Only";
      case TRADE_SELL_ONLY: return "Sell Only";
      default: return "Unknown";
   }
}

//+------------------------------------------------------------------+
//| Get MA method text                                               |
//+------------------------------------------------------------------+
string GetMAMethodText()
{
   switch(inp_ma_method)
   {
      case MA_SMA: return "Simple (SMA)";
      case MA_EMA: return "Exponential (EMA)";
      case MA_SMMA: return "Smoothed (SMMA)";
      case MA_LWMA: return "Linear Weighted (LWMA)";
      default: return "Unknown";
   }
}
//+------------------------------------------------------------------+