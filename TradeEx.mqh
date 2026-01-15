//+------------------------------------------------------------------+
//|                                                     TradeEx.mqh  |
//|  Наследник CTrade: обёртка позиций + ретраи по retcode + VIRTUAL |
//|  + видимые сообщения о виртуальных сделках (Print/Alert/Notify)  |
//+------------------------------------------------------------------+

#property copyright   "Kilax @kilax9276"
#property version     "1.07"
#property description "Класс обертка для CTrade. Добавляет возможности, а также виртуальную торговлю."

#property strict

// --- Структура информации о сделке ---
struct SLastDealInfo
{
   datetime t;       // время сделки
   string   sym;     // символ
   long     magic;   // magic
   int      entry;   // DEAL_ENTRY_*
   long     type;    // DEAL_TYPE_*
   double   vol;     // объем
   double   price;   // цена
   double   profit;  // прибыль
};

#ifndef __TRADE_EX_MQH__
#define __TRADE_EX_MQH__

#include <Trade/Trade.mqh>
#include <Arrays/ArrayObj.mqh>
#include "utils.mqh"

// ------------------ Виртуальная позиция ---------------------------
class CVirtPos : public CObject
{
public:
   ulong     ticket;
   string    symbol;
   ulong     magic;
   long      type;        // POSITION_TYPE_BUY / POSITION_TYPE_SELL
   double    volume;
   double    price_open;
   datetime  time;
   bool      selected;

   CVirtPos(): ticket(0), symbol(""), magic(0), type(0),
               volume(0.0), price_open(0.0), time(0), selected(false) {}
};


// ====================================================================
//   Виртуальная закрытая сделка (эквивалент реальной сделки MT5)
// ====================================================================
class CVirtDeal : public CObject
{
public:
   datetime t;
   string   sym;
   long     magic;
   int      entry;
   long     type;
   double   vol;
   double   price;
   double   profit;

   CVirtDeal(datetime _t,string _sym,long _mag,int _entry,long _type,
             double _vol,double _price,double _profit)
   {
      t=_t; sym=_sym; magic=_mag; entry=_entry;
      type=_type; vol=_vol; price=_price; profit=_profit;
   }
};

// ------------------ Класс торговли --------------------------------
class CTradeEx : public CTrade
{
private:
   uint       m_defaultCloseSlippage;
   string     m_symbol;
   ulong      m_myMagic;
   int        m_retries;
   int        m_retryDelayMs;

   // --- Виртуальный режим ---
   bool       m_virtualMode;
   ulong      m_nextVirtTicket;
   CArrayObj  m_vpos;           // массив указателей CVirtPos (как CObject*)
   CArrayObj  m_vdeals;         // виртуальные сделки (IN + OUT)
   int        m_selIndex;       // индекс «выбранной» позиции

   // --- Сообщения виртуальной торговли ---
   bool       m_vmsgPrint;      // печатать в журнал (Experts/Journal)
   bool       m_vmsgAlert;      // выводить Alert()
   bool       m_vmsgNotify;     // SendNotification()

   // --- Логировать входы/выходы
   bool      verboseLog;        
   
public:
   // Получить последнюю закрытую сделку
   // =====================================================================
   //   УНИВЕРСАЛЬНО: получить ПОСЛЕДНЮЮ закрытую сделку
   // =====================================================================
   bool GetLastClosedDeal(SLastDealInfo &out, bool use_magic = true)
   {
      // -----------------------------------------
      //     ВИРТУАЛЬНЫЙ РЕЖИМ
      // -----------------------------------------
      if(m_virtualMode)
      {
         // ищем последнюю виртуальную сделку ENTRY_OUT
         for(int i=m_vdeals.Total()-1; i>=0; i--)
         {
            CVirtDeal *d = (CVirtDeal*)m_vdeals.At(i);
            if(d.entry == DEAL_ENTRY_OUT)
            {
               out.t      = d.t;
               out.sym    = d.sym;
               out.magic  = d.magic;
               out.entry  = d.entry;
               out.type   = d.type;
               out.vol    = d.vol;
               out.price  = d.price;
               out.profit = d.profit;
               return true;
            }
         }
         return false;
      }

      // -----------------------------------------
      //     РЕАЛЬНАЯ ТОРГОВЛЯ
      // -----------------------------------------
      
      if(!HistorySelect(0, LONG_MAX))
      {
         Print("HistorySelect() failed");
         Comment("HistorySelect() failed");
         return false;
      }
            
      int total = HistoryDealsTotal();
      const string sym = m_symbol;
      const long   mg  = (long)m_myMagic;

      for(int i=total-1; i>=0; i--)
      {
         ulong ticket = HistoryDealGetTicket(i);
         if(ticket==0) continue;

         if(HistoryDealGetString(ticket, DEAL_SYMBOL)!=sym) continue;
         if(use_magic && mg!=0 && HistoryDealGetInteger(ticket, DEAL_MAGIC)!=mg) continue;

         int entry = (int)HistoryDealGetInteger(ticket, DEAL_ENTRY);
         if(entry!=DEAL_ENTRY_OUT && entry!=DEAL_ENTRY_OUT_BY &&
            entry!=DEAL_ENTRY_INOUT)
            continue;

         out.t      = (datetime)HistoryDealGetInteger(ticket, DEAL_TIME);
         out.sym    = HistoryDealGetString(ticket, DEAL_SYMBOL);
         out.magic  = HistoryDealGetInteger(ticket, DEAL_MAGIC);
         out.entry  = entry;
         out.type   = HistoryDealGetInteger(ticket, DEAL_TYPE);
         out.vol    = HistoryDealGetDouble(ticket, DEAL_VOLUME);
         out.price  = HistoryDealGetDouble(ticket, DEAL_PRICE);
         out.profit = HistoryDealGetDouble(ticket, DEAL_PROFIT);
         return true;
      }
      return false;
   }
   
   
   void SetDefaultCloseSlippage(const uint v) { m_defaultCloseSlippage = v; }
   uint DefaultCloseSlippage() const { return m_defaultCloseSlippage; }
   CTradeEx(const string symbol = NULL, const ulong magic = 0)
      : m_symbol(symbol), m_myMagic(magic),
        m_retries(2), m_retryDelayMs(250),
        m_virtualMode(false), m_nextVirtTicket(1), m_selIndex(-1),
        m_vmsgPrint(true), m_vmsgAlert(false), m_vmsgNotify(false), verboseLog(true)
   {
      m_defaultCloseSlippage = 5;

      if(m_symbol == NULL || m_symbol == "") m_symbol = _Symbol;
      if(magic != 0) CTrade::SetExpertMagicNumber(magic);
      m_vpos.Clear();
   }

   ~CTradeEx()
   {
      // аккуратно чистим виртуальные позиции при уничтожении
      for(int i=m_vpos.Total()-1; i>=0; --i)
      {
         CVirtPos *p = (CVirtPos*)m_vpos.At(i);
         if(p!=NULL) delete p;
      }
      m_vpos.Clear();
   }
   
   // ----------- Настройки ----------

   void SetVerboseLogState(bool newState){
      verboseLog = newState;
   }

   void   SetSymbol(const string sym) { m_symbol = (sym=="" ? _Symbol : sym); }
   string Symbol() const { return m_symbol; }

   // Не виртуальный метод в базовом CTrade — прячем и зовём базовый
   void   SetExpertMagicNumber(ulong magic)
   {
      m_myMagic = magic;
      CTrade::SetExpertMagicNumber(magic);
   }
   ulong  Magic() const { return m_myMagic; }

   void   SetRetries(const int retries, const int delay_ms = 250)
   {
      m_retries      = MathMax(0, retries);
      m_retryDelayMs = MathMax(0, delay_ms);
   }

   // ----------- Виртуальный режим ----------
   void EnableVirtualMode(const bool enable, const bool clear = true)
   {
      m_virtualMode = enable;
      if(clear)
      {
         for(int i=m_vpos.Total()-1; i>=0; --i)
         {
            CVirtPos *p = (CVirtPos*)m_vpos.At(i);
            if(p!=NULL) delete p;
         }
         m_vpos.Clear();
         m_selIndex = -1;
         m_nextVirtTicket = 1;
      }
      Print("[CTradeEx] VirtualMode=", (m_virtualMode?"ON":"OFF"));
   }

   bool IsVirtual() const { return m_virtualMode; }

   // ----------- Настройка сообщений виртуальной торговли ----------
   void SetVirtualMessaging(const bool print=true, const bool alert=false, const bool notify=false)
   {
      m_vmsgPrint  = print;
      m_vmsgAlert  = alert;
      m_vmsgNotify = notify;
      PrintFormat("[CTradeEx] Virtual messages: Print=%s, Alert=%s, Notify=%s",
                  (m_vmsgPrint?"ON":"OFF"), (m_vmsgAlert?"ON":"OFF"), (m_vmsgNotify?"ON":"OFF"));
   }

   // ----------- Обёртки позиций (заменяют глобальные функции) ----------
   int PositionsTotalAll() const
   {
      if(m_virtualMode) return m_vpos.Total();
      return ::PositionsTotal();
   }

   ulong PositionGetTicketByIndex(const int i)
   {
      if(m_virtualMode)
      {
         CVirtPos *p = (CVirtPos*)m_vpos.At(i);
         return (p==NULL ? 0 : p.ticket);
      }
      return ::PositionGetTicket(i);
   }

   bool PositionSelectByTicketEx(const ulong t)
   {
      if(m_virtualMode)
      {
         m_selIndex = -1;
         for(int i=0; i<m_vpos.Total(); ++i)
         {
            CVirtPos *p = (CVirtPos*)m_vpos.At(i);
            if(p==NULL) continue;
            if(p.ticket == t)
            {
               // снять выделение у всех
               for(int j=0; j<m_vpos.Total(); ++j)
               {
                  CVirtPos *q = (CVirtPos*)m_vpos.At(j);
                  if(q!=NULL) q.selected = false;
               }
               p.selected = true;
               m_selIndex = i;
               return true;
            }
         }
         return false;
      }
      return ::PositionSelectByTicket(t);
   }

   long PosInteger(ENUM_POSITION_PROPERTY_INTEGER prop)
   {
      if(m_virtualMode)
      {
         CVirtPos *p = GetSelected();
         if(p==NULL) return 0;
         switch(prop)
         {
            case POSITION_TYPE:   return p.type;
            case POSITION_MAGIC:  return (long)p.magic;
            case POSITION_TIME:   return (long)p.time;
            default:              return 0;
         }

      }
      return ::PositionGetInteger(prop);
   }

   bool PosInteger(ENUM_POSITION_PROPERTY_INTEGER prop, long &out)
   {
      out = PosInteger(prop);
      return true;
   }
   
   double PosDouble(ENUM_POSITION_PROPERTY_DOUBLE prop)
   {
      if(m_virtualMode)
      {
         CVirtPos *p = GetSelected();
         if(p==NULL) return 0.0;
         switch(prop)
         {
            case POSITION_VOLUME:      return p.volume;
            case POSITION_PRICE_OPEN:  return p.price_open;
            default:                   return 0.0;
         }

      }
      return ::PositionGetDouble(prop);
   }
   
   bool PosDouble(ENUM_POSITION_PROPERTY_DOUBLE prop, double &out)
   {
      out = PosDouble(prop);
      return true;
   }   

   string PosString(ENUM_POSITION_PROPERTY_STRING prop)
   {
      if(m_virtualMode)
      {
         CVirtPos *p = GetSelected();
         if(p==NULL) return "";
         switch(prop)
         {
            case POSITION_SYMBOL: return p.symbol;
            default:              return "";
         }

      }
      return ::PositionGetString(prop);
   }

   bool PosString(ENUM_POSITION_PROPERTY_STRING prop, string &out)
   {
      out = PosString(prop);
      return true;
   }

   
   // Удобный выбор позиции по произвольному символу (с учётом текущего magic)
   bool PositionSelectSymbol(const string sym)
   {
      const int total = PositionsTotalAll();
      for(int i=0; i<total; ++i)
      {
         const ulong t = PositionGetTicketByIndex(i);
         if(!PositionSelectByTicketEx(t)) continue;
         const string s = PosString(POSITION_SYMBOL);
         const long   mg = (long)PosInteger(POSITION_MAGIC);
         if(s == sym && (ulong)mg == m_myMagic)
            return true;
      }
      return false;
   }
// Поиск/выбор позиции по symbol+magic — как в советнике
   bool FindOwnPosition(ulong &ticket_out)
   {
      const int total = PositionsTotalAll();
      for(int i=0; i<total; ++i)
      {
         const ulong t = PositionGetTicketByIndex(i);
         if(!PositionSelectByTicketEx(t)) continue;
         const string sym = PosString(POSITION_SYMBOL);
         const long   mg  = (long)PosInteger(POSITION_MAGIC);
         if(sym == m_symbol && (ulong)mg == m_myMagic)
         {
            ticket_out = t;
            return true;
         }
      }
      return false;
   }

   bool SelectOwnPosition(ulong &ticket_cache)
   {
      ulong t = 0;
      if(!FindOwnPosition(t)) return false;
      ticket_cache = t;
      return PositionSelectByTicketEx(ticket_cache);
   }

   bool InPosition(ulong &ticket_cache)
   {
      return SelectOwnPosition(ticket_cache);
   }

   // ----------- Котировки ----------
   bool   EnsureTick() const { MqlTick tk; return SymbolInfoTick(m_symbol, tk); }
   double CurrentBid() const { MqlTick tk; SymbolInfoTick(m_symbol, tk); return tk.bid; }
   double CurrentAsk() const { MqlTick tk; SymbolInfoTick(m_symbol, tk); return tk.ask; }

   // ----------- Торговые операции (реал/вирт) ----------
   bool Buy(double lots, double price=0.0, double sl=0.0, double tp=0.0, const string comment="")
   {
      if(!EnsureTick()) return Fail("Buy: SymbolInfoTick failed");
      if(price <= 0.0) price = CurrentAsk();
      NormalizeTradeParams(lots, sl, tp, price);

      if(m_virtualMode)
      {
         if (verboseLog){
            create_screen_shot(TimeSafeNow()+"-Buy-Virtual", m_myMagic, m_symbol); 
         }
         return VirtOpen(POSITION_TYPE_BUY, lots, price);
      }

      for(int i=0; i<=m_retries; ++i)
      {
         ResetLastError();
         if(CTrade::Buy(lots, m_symbol, price, sl, tp, comment))
         {
            if (verboseLog){
               create_screen_shot(TimeSafeNow()+"-Buy-OK", m_myMagic, m_symbol); 
            }
            return LogOk("Buy", lots, price, sl, tp);
         }

         const uint rc = ResultRetcode();
         
         if (IsDoneRetcode(rc)) 
         {
            if (verboseLog){
               create_screen_shot(TimeSafeNow()+"-Buy-OK2", m_myMagic, m_symbol); 
            }
            return LogOk("Buy#2", lots, price, sl, tp);
         }
         
         if(!IsRetryableRetcode(rc))
         {
            if (verboseLog){
               create_screen_shot(TimeSafeNow()+"-Buy-Fail", m_myMagic, m_symbol); 
            }
            return LogFail("Buy", rc);
         }

         Sleep(m_retryDelayMs);
      }
      return false;
   }

   bool Sell(double lots, double price=0.0, double sl=0.0, double tp=0.0, const string comment="")
   {
      if(!EnsureTick()) return Fail("Sell: SymbolInfoTick failed");
      if(price <= 0.0) price = CurrentBid();
      NormalizeTradeParams(lots, sl, tp, price);

      if(m_virtualMode) 
      {
         if (verboseLog){
            create_screen_shot(TimeSafeNow()+"-Sell-Virtual", m_myMagic, m_symbol); 
         }
         return VirtOpen(POSITION_TYPE_SELL, lots, price);
      }      

      for(int i=0; i<=m_retries; ++i)
      {
         ResetLastError();
         if(CTrade::Sell(lots, m_symbol, price, sl, tp, comment))
         {
            if (verboseLog){
               create_screen_shot(TimeSafeNow()+"-Sell-OK", m_myMagic, m_symbol); 
            }
            return LogOk("Sell", lots, price, sl, tp);
         }

         const uint rc = ResultRetcode();
         if (IsDoneRetcode(rc))         
         {
            if (verboseLog){
               create_screen_shot(TimeSafeNow()+"-Sell-OK2", m_myMagic, m_symbol); 
            }
            return LogOk("Sell#2", lots, price, sl, tp);
         }
         
         if(!IsRetryableRetcode(rc))
         {
            if (verboseLog){
               create_screen_shot(TimeSafeNow()+"-Sell-Fail", m_myMagic, m_symbol); 
            }
            return LogFail("Sell", rc);
         }

         Sleep(m_retryDelayMs);
      }
      return false;
   }

   bool PositionClose(const ulong ticket)
   {
      if(ticket==0) return Fail("PositionClose: ticket==0");

      if(m_virtualMode)
      {
         if (verboseLog){
            create_screen_shot(TimeSafeNow()+"-Close-Virtual-"+IntegerToString(ticket), m_myMagic, m_symbol); 
         }
         return VirtClose(ticket);
      }

      if(!PositionSelectByTicketEx(ticket)) return Fail("PositionClose: ticket not found");
      const uint slippage = m_defaultCloseSlippage;

      for(int i=0; i<=m_retries; ++i)
      {
         ResetLastError();
         if(CTrade::PositionClose(ticket, slippage))
         {
            if (verboseLog){
               create_screen_shot(TimeSafeNow()+"-Close-OK-"+IntegerToString(ticket), m_myMagic, m_symbol); 
            }
            Print("[CTradeEx] PositionClose OK, ticket=", ticket);
            return true;
         }
         const uint rc = ResultRetcode();

         if (IsDoneRetcode(rc)) {
            if (verboseLog){
               create_screen_shot(TimeSafeNow()+"-Close-OK2-"+IntegerToString(ticket), m_myMagic, m_symbol); 
            }
            Print("[CTradeEx] PositionClose#2 OK, ticket=", ticket); 
            return true;
         }
         
         if(!IsRetryableRetcode(rc)){
            if (verboseLog){
               create_screen_shot(TimeSafeNow()+"-Close-Fail-"+IntegerToString(ticket), m_myMagic, m_symbol); 
            }
            return LogFail("PositionClose", rc, ticket);
         }

         Sleep(m_retryDelayMs);
      }
      return false;
   }
   bool PositionClose(const ulong ticket, const uint slippage)
   {
      if(ticket==0) return Fail("PositionClose: ticket==0");
      if(m_virtualMode) {
         if (verboseLog){
            create_screen_shot(TimeSafeNow()+"-Close-Virtual-"+IntegerToString(ticket), m_myMagic, m_symbol); 
         }
         return VirtClose(ticket);
      }
      if(!PositionSelectByTicketEx(ticket)) return Fail("PositionClose: ticket not found");
      for(int i=0; i<=m_retries; ++i)
      {
         ResetLastError();
         if(CTrade::PositionClose(ticket, slippage))
         {
            if (verboseLog){
               create_screen_shot(TimeSafeNow()+"-Close-OK-"+IntegerToString(ticket), m_myMagic, m_symbol); 
            }
            Print("[CTradeEx] PositionClose OK, ticket=", ticket);
            return true;
         }
         const uint rc = ResultRetcode();

         if (IsDoneRetcode(rc)) {
            if (verboseLog){
               create_screen_shot(TimeSafeNow()+"-Close-OK2-"+IntegerToString(ticket), m_myMagic, m_symbol); 
            }
            Print("[CTradeEx] PositionClose#2 OK, ticket=", ticket); 
            return true;
         }

         if(!IsRetryableRetcode(rc)){
            if (verboseLog){
               create_screen_shot(TimeSafeNow()+"-Close-Fail-"+IntegerToString(ticket), m_myMagic, m_symbol); 
            }
            return LogFail("PositionClose", rc, ticket);
         }
         Sleep(m_retryDelayMs);
      }
      return false;
   }


private:


   // -----------------------------------------------------------
   //   НАЙТИ виртуальную позицию по тикету
   // -----------------------------------------------------------
   CVirtPos* FindVirt(const ulong ticket)
   {
      for(int i=0;i<m_vpos.Total();i++)
      {
         CVirtPos *p = (CVirtPos*)m_vpos.At(i);
         if(p.ticket == ticket) return p;
      }
      return NULL;
   }


   bool RemoveVirtPos(const ulong ticket){
      for(int i=0; i<m_vpos.Total(); ++i)
      {
         CVirtPos *p = (CVirtPos*)m_vpos.At(i);
         if(p==NULL) continue;
         if(p.ticket == ticket)
         {
            delete p;
            m_vpos.Delete(i);
            if(m_selIndex==i) m_selIndex=-1;
            return true;
         }
      }
      return false;   
   }
      
   // ----------- Виртуальные действия ----------
   bool VirtOpen(const long type, const double volume, const double price_open)
   {
      // Если уже есть виртуальная позиция того же символа / магика / направления,
      // то накапливаем объём и пересчитываем среднюю цену (сумма/количество).
      for(int i=0; i<m_vpos.Total(); ++i)
      {
         CVirtPos *p = (CVirtPos*)m_vpos.At(i);
         if(p==NULL) continue;
         if(p.symbol == m_symbol && p.magic == m_myMagic && p.type == type)
         {
            double old_vol = p.volume;
            double add_vol = volume;
            double new_vol = old_vol + add_vol;
            if(new_vol <= 0.0)
               return Fail("VirtOpen: non-positive resulting volume");

            double new_price = (p.price_open*old_vol + price_open*add_vol) / new_vol;

            p.volume     = new_vol;
            p.price_open = new_price;

            // Обновим соответствующую виртуальную сделку DEAL_ENTRY_IN,
            // чтобы она отражала агрегированный вход.
            for(int j=m_vdeals.Total()-1; j>=0; --j)
            {
               CVirtDeal *d = (CVirtDeal*)m_vdeals.At(j);
               if(d==NULL) continue;
               if(d.sym == m_symbol &&
                  d.magic == (long)m_myMagic &&
                  d.entry == DEAL_ENTRY_IN &&
                  d.type  == (type==POSITION_TYPE_BUY ? DEAL_TYPE_BUY : DEAL_TYPE_SELL))
               {
                  double d_old_vol = d.vol;
                  double d_new_vol = d_old_vol + add_vol;
                  if(d_new_vol > 0.0)
                  {
                     double d_new_price = (d.price*d_old_vol + price_open*add_vol) / d_new_vol;
                     d.vol   = d_new_vol;
                     d.price = d_new_price;
                  }
                  break;
               }
            }

            const string msg_add = StringFormat("[VIRTUAL] %s ADD  sym=%s  magic=%I64u  lots_add=%.2f  lots_total=%.2f  price_avg=%.5f  ticket=%I64u  time=%s",
                                                (type==POSITION_TYPE_BUY?"BUY":"SELL"),
                                                p.symbol, p.magic, add_vol, p.volume, p.price_open, p.ticket,
                                                TimeToString(TimeCurrent(), TIME_DATE|TIME_MINUTES|TIME_SECONDS));
            SendVirtMessage(msg_add);
            return (p.ticket > 0);
         }
      }

      // Если подходящей позиции нет — открываем новую.
      CVirtPos *p = new CVirtPos;
      if(p==NULL) return Fail("VirtOpen: no memory");

      p.ticket     = m_nextVirtTicket++;
      p.symbol     = m_symbol;
      p.magic      = m_myMagic;
      p.type       = type;
      p.volume     = volume;
      p.price_open = price_open;
      p.time       = TimeCurrent();
      p.selected   = false;

      m_vpos.Add(p);

      const string msg = StringFormat("[VIRTUAL] %s OPEN  sym=%s  magic=%I64u  lots=%.2f  price=%.5f  ticket=%I64u  time=%s",
                                      (type==POSITION_TYPE_BUY?"BUY":"SELL"),
                                      p.symbol, p.magic, p.volume, p.price_open, p.ticket,
                                      TimeToString(p.time, TIME_DATE|TIME_MINUTES|TIME_SECONDS));

      // ---- Регистрируем виртуальную сделку DEAL_ENTRY_IN ----
      CVirtDeal *vd = new CVirtDeal(
         TimeCurrent(),
         p.symbol,
         p.magic,
         DEAL_ENTRY_IN,
         (type==POSITION_TYPE_BUY?DEAL_TYPE_BUY:DEAL_TYPE_SELL),
         p.volume,
         p.price_open,
         0.0
      );
      m_vdeals.Add(vd);                                        
                                      
      SendVirtMessage(msg);

      return (p.ticket > 0);    
   }


   bool VirtClose(const ulong ticket)
   {
   
      CVirtPos *vp = FindVirt(ticket);
      if(vp == NULL) {
         return Fail("VirtClose: ticket not found");
      }
      
      double close_price = SymbolInfoDouble(m_symbol, vp.type==POSITION_TYPE_BUY?SYMBOL_BID:SYMBOL_ASK);
      
      double profit = (close_price - vp.price_open) * vp.volume * (vp.type==POSITION_TYPE_BUY?1:-1);

      // ---- Регистрируем сделку DEAL_ENTRY_OUT ----
      CVirtDeal *vd = new CVirtDeal(
         TimeCurrent(),
         vp.symbol,
         vp.magic,
         DEAL_ENTRY_OUT,
         (vp.type==POSITION_TYPE_BUY?DEAL_TYPE_SELL:DEAL_TYPE_BUY),
         vp.volume,
         close_price,
         profit
      );
      m_vdeals.Add(vd);         
         
      const string msg = StringFormat("[VIRTUAL] CLOSE  sym=%s  magic=%I64u  %s lots=%.2f @ %.5f  ticket=%I64u  time=%s",
                                      vp.symbol, vp.magic,
                                      (vp.type==POSITION_TYPE_BUY?"BUY":"SELL"),
                                      vp.volume, vp.price_open, vp.ticket,
                                      TimeToString(TimeCurrent(), TIME_DATE|TIME_MINUTES|TIME_SECONDS));
      SendVirtMessage(msg);         
         
      return RemoveVirtPos(ticket);

   }

   // Унифицированная отправка сообщений (Print/Alert/Notify)
   void SendVirtMessage(const string msg) const
   {
      if(m_vmsgPrint)
         Print("[CTradeEx] ", msg);

      if(m_vmsgAlert)
         Alert(msg);

      if(m_vmsgNotify && TerminalInfoInteger(TERMINAL_NOTIFICATIONS_ENABLED))
         SendNotification(msg);
   }

   CVirtPos* GetSelected()
   {
      if(m_selIndex<0 || m_selIndex>=m_vpos.Total()) return NULL;
      return (CVirtPos*)m_vpos.At(m_selIndex);
   }

   // ----------- Общие утилиты ----------
   void NormalizeTradeParams(double &lots, double &sl, double &tp, double &price) const
   {
      const double step = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);
      const double minv = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
      const double maxv = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MAX);
      if(step > 0.0) lots = MathFloor(lots/step)*step;
      lots = MathMax(minv, MathMin(maxv, lots));

      const int digits = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
      if(sl    > 0.0) sl    = NormalizeDouble(sl, digits);
      if(tp    > 0.0) tp    = NormalizeDouble(tp, digits);
      if(price > 0.0) price = NormalizeDouble(price, digits);
   }

   // Повторяем только при реквоте/изменении цены
   bool IsDoneRetcode(const uint rc) const
   {
      if(rc == TRADE_RETCODE_DONE)        return true;
      if(rc == TRADE_RETCODE_DONE_PARTIAL)  return true;
      return false;
   }

   // Повторяем только при реквоте/изменении цены
   bool IsRetryableRetcode(const uint rc) const
   {
      if(rc == TRADE_RETCODE_REQUOTE)        return true;
      if(rc == TRADE_RETCODE_PRICE_CHANGED)  return true;
      return false;
   }

   bool Fail(const string msg) const
   {
      Print("[CTradeEx] ", msg, " (last_error=", GetLastError(), ")");
      return false;
   }

   bool LogOk(const string what, const double lots, const double price, const double sl, const double tp) const
   {
      PrintFormat("[CTradeEx] %s OK: %.2f @ %.5f (SL=%.5f, TP=%.5f) sym=%s magic=%I64u",
                  what, lots, price, sl, tp, m_symbol, m_myMagic);
      return true;
   }

   bool LogFail(const string what, const uint rc, const ulong ticket=0) const
   {
      const string rc_desc = ResultRetcodeDescription();
      if(ticket)
         PrintFormat("[CTradeEx] %s FAIL (ticket=%I64u), retcode=%u (%s)", what, ticket, rc, rc_desc);
      else
         PrintFormat("[CTradeEx] %s FAIL, retcode=%u (%s)", what, rc, rc_desc);
      return false;
   }
};

#endif // __TRADE_EX_MQH__
