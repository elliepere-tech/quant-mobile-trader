use std::collections::HashMap;

use crate::models::{round_to_tick, Instrument, KlineBar, PriceLevel, QuoteTick};

/// Deterministic LCG pseudo-random generator (no extra external rand crate needed).
#[derive(Debug, Clone)]
struct SimpleRng {
    state: u64,
}

impl SimpleRng {
    fn new(seed: u64) -> Self {
        Self { state: seed }
    }

    fn next_u64(&mut self) -> u64 {
        self.state = self
            .state
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        self.state
    }

    /// Uniform in [0.0, 1.0)
    fn next_f64(&mut self) -> f64 {
        let bits = self.next_u64() >> 11;
        (bits as f64) / ((1u64 << 53) as f64)
    }

    /// Approximate normal distribution centered at 0 via Irwin-Hall (sum of 6 uniforms - 3).
    fn next_approx_normal(&mut self) -> f64 {
        let mut sum = 0.0;
        for _ in 0..6 {
            sum += self.next_f64();
        }
        (sum - 3.0) * 0.7
    }
}

pub struct MarketSimulator {
    rng: SimpleRng,
    instruments: Vec<Instrument>,
    quotes: HashMap<String, QuoteTick>,
    klines: HashMap<String, Vec<KlineBar>>,
    tick_counter: u64,
    now_ms: u64,
}

impl MarketSimulator {
    pub fn new(seed: u64) -> Self {
        let instruments = vec![
            Instrument {
                symbol: "rb2605".to_string(),
                name: "螺纹钢2605".to_string(),
                exchange: "SHFE".to_string(),
                tick_size: 1.0,
                multiplier: 10.0,
                margin_rate: 0.10,
                commission_per_lot: 4.5,
            },
            Instrument {
                symbol: "ag2606".to_string(),
                name: "沪银2606".to_string(),
                exchange: "SHFE".to_string(),
                tick_size: 1.0,
                multiplier: 15.0,
                margin_rate: 0.12,
                commission_per_lot: 6.0,
            },
            Instrument {
                symbol: "au2606".to_string(),
                name: "沪金2606".to_string(),
                exchange: "SHFE".to_string(),
                tick_size: 0.02,
                multiplier: 1000.0,
                margin_rate: 0.10,
                commission_per_lot: 10.0,
            },
            Instrument {
                symbol: "IF2606".to_string(),
                name: "沪深300股指2606".to_string(),
                exchange: "CFFEX".to_string(),
                tick_size: 0.2,
                multiplier: 300.0,
                margin_rate: 0.12,
                commission_per_lot: 28.0,
            },
        ];

        let initial_prices = [
            ("rb2605", 3420.0),
            ("ag2606", 7850.0),
            ("au2606", 628.40),
            ("IF2606", 3960.0),
        ];

        let mut sim = Self {
            rng: SimpleRng::new(seed),
            instruments,
            quotes: HashMap::new(),
            klines: HashMap::new(),
            tick_counter: 0,
            now_ms: 1_764_740_000_000,
        };

        for (sym, base_price) in initial_prices {
            if let Some(inst) = sim.instruments.iter().find(|i| i.symbol == sym).cloned() {
                sim.seed_symbol(&inst, base_price);
            }
        }

        sim
    }

    fn seed_symbol(&mut self, inst: &Instrument, base_price: f64) {
        let mut bars = Vec::with_capacity(60);
        let mut price = base_price;
        let start_ms = self.now_ms - 60 * 60_000;

        for idx in 0..60u64 {
            let open = price;
            let mut high = open;
            let mut low = open;
            let mut vol = 0u64;

            for _ in 0..5 {
                let step = self.rng.next_approx_normal() * inst.tick_size * 2.2;
                price = round_to_tick((price + step).max(inst.tick_size * 10.0), inst.tick_size);
                if price > high {
                    high = price;
                }
                if price < low {
                    low = price;
                }
                vol += 50 + (self.rng.next_u64() % 220);
            }

            bars.push(KlineBar {
                timestamp_ms: start_ms + idx * 60_000,
                open,
                high,
                low,
                close: price,
                volume: vol,
            });
        }

        let open = bars.first().map(|b| b.open).unwrap_or(base_price);
        let high = bars.iter().map(|b| b.high).fold(price, f64::max);
        let low = bars.iter().map(|b| b.low).fold(price, f64::min);
        let total_vol: u64 = bars.iter().map(|b| b.volume).sum();

        let quote = self.build_quote(inst, price, base_price, open, high, low, total_vol);
        self.quotes.insert(inst.symbol.clone(), quote);
        self.klines.insert(inst.symbol.clone(), bars);
    }

    fn build_quote(
        &mut self,
        inst: &Instrument,
        last_price: f64,
        pre_close: f64,
        open: f64,
        high: f64,
        low: f64,
        volume: u64,
    ) -> QuoteTick {
        let mut asks = Vec::with_capacity(5);
        let mut bids = Vec::with_capacity(5);

        for level in 1..=5 {
            let ask_p = round_to_tick(last_price + (level as f64) * inst.tick_size, inst.tick_size);
            let bid_p = round_to_tick(
                (last_price - ((level - 1) as f64) * inst.tick_size).max(inst.tick_size),
                inst.tick_size,
            );
            asks.push(PriceLevel {
                price: ask_p,
                volume: 15 + (self.rng.next_u64() % 180) as u32,
            });
            bids.push(PriceLevel {
                price: bid_p,
                volume: 15 + (self.rng.next_u64() % 180) as u32,
            });
        }

        let change = round_to_tick(last_price - pre_close, inst.tick_size / 10.0);
        let change_pct = if pre_close > 0.0 {
            (change / pre_close) * 100.0
        } else {
            0.0
        };

        QuoteTick {
            symbol: inst.symbol.clone(),
            last_price,
            pre_close,
            open,
            high,
            low,
            volume,
            change,
            change_pct,
            asks,
            bids,
            timestamp_ms: self.now_ms,
        }
    }

    pub fn step(&mut self) -> Vec<QuoteTick> {
        self.tick_counter += 1;
        self.now_ms += 1_000;
        let instruments = self.instruments.clone();
        let mut updated = Vec::with_capacity(instruments.len());

        for inst in &instruments {
            let prev = match self.quotes.get(&inst.symbol) {
                Some(q) => q.clone(),
                None => continue,
            };

            // Mean-reverting micro-drift + volatility so grid strategies get rich oscillation
            let mean_reversion = (prev.pre_close - prev.last_price) * 0.012;
            let shock = self.rng.next_approx_normal() * inst.tick_size * 1.8;
            let next_price = round_to_tick(
                (prev.last_price + mean_reversion + shock).max(inst.tick_size * 10.0),
                inst.tick_size,
            );

            let high = prev.high.max(next_price);
            let low = prev.low.min(next_price);
            let delta_vol = 20 + (self.rng.next_u64() % 140);
            let volume = prev.volume + delta_vol;

            let next_quote =
                self.build_quote(inst, next_price, prev.pre_close, prev.open, high, low, volume);
            self.quotes.insert(inst.symbol.clone(), next_quote.clone());

            // Update K-line bars (new bar every 8 ticks for lively chart updates)
            if let Some(bars) = self.klines.get_mut(&inst.symbol) {
                if self.tick_counter % 8 == 0 || bars.is_empty() {
                    bars.push(KlineBar {
                        timestamp_ms: self.now_ms,
                        open: prev.last_price,
                        high: prev.last_price.max(next_price),
                        low: prev.last_price.min(next_price),
                        close: next_price,
                        volume: delta_vol,
                    });
                    if bars.len() > 120 {
                        bars.remove(0);
                    }
                } else if let Some(last_bar) = bars.last_mut() {
                    last_bar.close = next_price;
                    last_bar.high = last_bar.high.max(next_price);
                    last_bar.low = last_bar.low.min(next_price);
                    last_bar.volume += delta_vol;
                }
            }

            updated.push(next_quote);
        }

        updated
    }

    pub fn instruments(&self) -> &[Instrument] {
        &self.instruments
    }

    pub fn instrument(&self, symbol: &str) -> Option<&Instrument> {
        self.instruments.iter().find(|i| i.symbol == symbol)
    }

    pub fn quote(&self, symbol: &str) -> Option<&QuoteTick> {
        self.quotes.get(symbol)
    }

    pub fn all_quotes(&self) -> Vec<QuoteTick> {
        self.instruments
            .iter()
            .filter_map(|i| self.quotes.get(&i.symbol).cloned())
            .collect()
    }

    pub fn all_klines(&self) -> HashMap<String, Vec<KlineBar>> {
        self.klines.clone()
    }

    pub fn now_ms(&self) -> u64 {
        self.now_ms
    }
}
