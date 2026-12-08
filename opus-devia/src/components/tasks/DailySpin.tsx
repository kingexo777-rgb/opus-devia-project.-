import { useCallback, useEffect, useMemo, useState } from "react";
import { supabase } from "../../lib/supabase";
import "./DailySpin.css";

type TicketColor = "green" | "blue" | "gold";

type DailyChallenge = {
  id: string;
  title: string;
  description: string;
  phase_theme: string | null;
  is_completed: boolean;
  challenge_date: string;
};

type SpinTicket = {
  id: string;
  cycle_number: number;
  milestone: number;
  color: TicketColor;
  status: "available" | "redeemed";
  reward_snapshot: Record<string, string | number> | null;
};

type DailySpinState = {
  circuit: { id: string; cycle_number: number; current_position: number };
  challenge: DailyChallenge | null;
  tickets: SpinTicket[];
  characterCreditsRemaining: number;
  tollFreeExpiresAt: string | null;
  activeMultiplier: { multiplier: number; expires_at: string } | null;
  history: Array<{
    cycle_number: number;
    completed_at: string;
    tickets: Array<{ color: TicketColor; milestone: number; reward_snapshot: SpinReward | null }>;
  }>;
};

type SpinReward = Record<string, string | number>;

const SPACE_COUNT = 30;
const MILESTONE_COLORS: Record<number, TicketColor> = { 10: "green", 20: "blue", 30: "gold" };
const SPIN_REVEAL_MS = 1750;

function formatTimeRemaining(expiresAt: string, now: number): string {
  const minutes = Math.max(0, Math.ceil((new Date(expiresAt).getTime() - now) / 60_000));
  const days = Math.floor(minutes / 1440);
  const hours = Math.floor((minutes % 1440) / 60);
  const remainder = minutes % 60;
  if (days > 0) return `${days}d ${hours}h remaining`;
  if (hours > 0) return `${hours}h ${remainder}m remaining`;
  return `${remainder}m remaining`;
}

function wait(duration: number) {
  return new Promise((resolve) => window.setTimeout(resolve, duration));
}

function rewardDescription(reward: SpinReward | null | undefined): string {
  if (!reward) return "Reward saved";
  if (typeof reward.label === "string") return reward.label;
  if (reward.type === "xp") return `+${reward.amount} XP`;
  if (reward.type === "characters") return "5,000 free mentor-message characters";
  if (reward.type === "toll_free") return "5 days toll-free";
  if (reward.type === "xp_multiplier") return "5× XP for 24 hours";
  return "Reward unlocked";
}

function SpaceIcon({ color }: { color?: TicketColor }) {
  return <span aria-hidden="true" className={`daily-spin-space-icon ${color ? `is-${color}` : ""}`} />;
}

export default function DailySpin() {
  const [spinState, setSpinState] = useState<DailySpinState | null>(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [errorMessage, setErrorMessage] = useState("");
  const [spinning, setSpinning] = useState(false);
  const [revealedReward, setRevealedReward] = useState<SpinReward | null>(null);
  const [selectedTicket, setSelectedTicket] = useState<SpinTicket | null>(null);
  const [now, setNow] = useState(() => Date.now());

  useEffect(() => {
    const timer = window.setInterval(() => setNow(Date.now()), 60_000);
    return () => window.clearInterval(timer);
  }, []);

  const refresh = useCallback(async () => {
    const { data, error } = await supabase.rpc("daily_spin_get_state");
    if (error) throw error;
    setSpinState(data as DailySpinState);
  }, []);

  const handleRetry = useCallback(async () => {
    setLoading(true);
    setErrorMessage("");
    try {
      await refresh();
    } catch {
      setErrorMessage("Daily Spin could not load. Check your connection and try again.");
    } finally {
      setLoading(false);
    }
  }, [refresh]);

  useEffect(() => {
    let alive = true;
    const load = async () => {
      try {
        const { data, error } = await supabase.rpc("daily_spin_get_state");
        if (error) throw error;
        if (alive) setSpinState(data as DailySpinState);
      } catch {
        if (alive) setErrorMessage("Daily Spin could not load. Check your connection and try again.");
      } finally {
        if (alive) setLoading(false);
      }
    };
    void load();
    return () => { alive = false; };
  }, []);

  const currentPosition = spinState?.circuit.current_position ?? 0;
  const progressPercent = (currentPosition / SPACE_COUNT) * 100;
  const spaces = useMemo(() => Array.from({ length: SPACE_COUNT }, (_, index) => {
    const number = index + 1;
    const row = Math.floor(index / 6);
    const column = index % 6;
    return {
      number,
      row: row + 1,
      column: (row % 2 === 0 ? column : 5 - column) + 1,
      color: MILESTONE_COLORS[number],
    };
  }), []);

  const handleComplete = useCallback(async () => {
    const challenge = spinState?.challenge;
    if (!challenge || challenge.is_completed || busy) return;
    setBusy(true);
    setErrorMessage("");
    try {
      const { error } = await supabase.rpc("daily_spin_complete_challenge", {
        p_challenge_id: challenge.id,
      });
      if (error) throw error;
      await refresh();
    } catch {
      setErrorMessage("That challenge could not be completed. Refresh and try again.");
    } finally {
      setBusy(false);
    }
  }, [busy, refresh, spinState]);

  const openTicket = (ticket: SpinTicket) => {
    if (busy || ticket.status !== "available") return;
    setErrorMessage("");
    setRevealedReward(null);
    setSelectedTicket(ticket);
  };

  const handleSpinNow = useCallback(async () => {
    const ticket = selectedTicket;
    if (busy || !ticket || ticket.status !== "available") return;
    setBusy(true);
    setSpinning(true);
    setRevealedReward(null);
    setErrorMessage("");
    try {
      const { data, error } = await supabase.rpc("daily_spin_redeem_ticket", {
        p_ticket_id: ticket.id,
      });
      if (error) throw error;
      const result = data as { reward: SpinReward; state: DailySpinState };
      const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
      if (!reducedMotion) await wait(SPIN_REVEAL_MS);
      setSpinning(false);
      setRevealedReward(result.reward);
      setSpinState(result.state);
      setSelectedTicket(null);
      if (result.reward.type === "xp") {
        window.dispatchEvent(new Event("user_xp_updated"));
      }
    } catch {
      setSpinning(false);
      setErrorMessage("The ticket could not be redeemed. Please try again.");
    } finally {
      setBusy(false);
    }
  }, [busy, selectedTicket]);

  const closeReveal = () => {
    if (spinning) return;
    setRevealedReward(null);
    setSelectedTicket(null);
  };

  return (
    <article className="daily-spin-card" aria-labelledby="daily-spin-title">
      <header className="daily-spin-header">
        <div>
          <div className="daily-spin-kicker">YOUR 30-DAY CIRCUIT</div>
          <h2 id="daily-spin-title">Daily Spin</h2>
          <p>One completed challenge. One step forward.</p>
        </div>
        <div className="daily-spin-count" aria-label={`${currentPosition} of 30 spaces completed`}>
          <strong>{currentPosition}<span> / 30</span></strong>
          <small>SPACES</small>
        </div>
      </header>

      <div className="daily-spin-progress" aria-label={`${Math.round(progressPercent)} percent complete`}>
        <div className="daily-spin-progress-track"><span style={{ width: `${progressPercent}%` }} /></div>
        <div className="daily-spin-progress-caption">
          <span>Cycle {spinState?.circuit.cycle_number ?? "—"}</span>
          <span>{SPACE_COUNT - currentPosition} spaces remaining</span>
        </div>
      </div>

      {spinState && (spinState.activeMultiplier || spinState.tollFreeExpiresAt || spinState.characterCreditsRemaining > 0) && (
        <section className="daily-spin-active-rewards" aria-label="Active rewards">
          {spinState.activeMultiplier && new Date(spinState.activeMultiplier.expires_at).getTime() > now && (
            <span><strong>{spinState.activeMultiplier.multiplier}× XP</strong>{formatTimeRemaining(spinState.activeMultiplier.expires_at, now)}</span>
          )}
          {spinState.tollFreeExpiresAt && new Date(spinState.tollFreeExpiresAt).getTime() > now && (
            <span><strong>Toll-free access</strong>{formatTimeRemaining(spinState.tollFreeExpiresAt, now)}</span>
          )}
          {(spinState.characterCreditsRemaining ?? 0) > 0 && (
            <span><strong>{spinState.characterCreditsRemaining.toLocaleString()} characters</strong>available for mentor replies</span>
          )}
        </section>
      )}

      <section className="daily-spin-path" aria-label="30-space circuit path">
        {loading ? <div className="daily-spin-loading" aria-label="Loading Daily Spin" /> : spaces.map((space) => {
          const reached = space.number <= currentPosition;
          const current = space.number === currentPosition + 1 && currentPosition < SPACE_COUNT;
          return (
            <div
              key={space.number}
              className={`daily-spin-space ${reached ? "is-reached" : ""} ${current ? "is-next" : ""} ${space.color ? `is-milestone is-${space.color}` : ""}`}
              style={{ gridRow: space.row, gridColumn: space.column }}
              aria-label={`Space ${space.number}${space.color ? `, ${space.color} ticket milestone` : ""}${reached ? ", completed" : ""}`}
              title={`Day ${space.number}${space.color ? ` · ${space.color} ticket` : ""}`}
            >
              <span className="daily-spin-space-number">{space.number}</span>
              {space.color && <SpaceIcon color={space.color} />}
            </div>
          );
        })}
      </section>

      <div className="daily-spin-milestone-legend" aria-label="Ticket milestones">
        <span><i className="is-green" />Day 10 · Green</span>
        <span><i className="is-blue" />Day 20 · Blue</span>
        <span><i className="is-gold" />Day 30 · Gold</span>
      </div>

      <section className="daily-spin-challenge" aria-live="polite">
        <div className="daily-spin-challenge-topline">
          <span className="daily-spin-section-label">TODAY’S CHALLENGE</span>
          {spinState?.challenge?.is_completed && <span className="daily-spin-complete-tag">Completed</span>}
        </div>
        {loading ? <div className="daily-spin-challenge-skeleton" /> : spinState?.challenge ? (
          <>
            <h3>{spinState.challenge.title}</h3>
            <p>{spinState.challenge.description}</p>
            {spinState.challenge.is_completed ? (
              <div className="daily-spin-success-note">Your progress is saved. Come back tomorrow for the next step.</div>
            ) : (
              <button className="daily-spin-primary" onClick={handleComplete} disabled={busy}>
                {busy ? "Saving progress…" : "Complete today’s challenge"}
              </button>
            )}
          </>
        ) : (
          <div className="daily-spin-finish-note">
            {!spinState ? "Your circuit is waiting to load." : spinState.circuit.current_position === 30 ? "Circuit complete. Redeem your gold ticket to begin a fresh 30-day path." : spinState.circuit.current_position === 0 && spinState.history.length > 0 ? "Your next circuit starts tomorrow. Your previous progress and rewards are saved." : "Today’s challenge is being prepared. Check back shortly."}
          </div>
        )}
      </section>

      <section className="daily-spin-tickets" aria-labelledby="daily-spin-tickets-title">
        <div className="daily-spin-ticket-heading">
          <div>
            <span className="daily-spin-section-label">MILESTONE REWARDS</span>
            <h3 id="daily-spin-tickets-title">Your tickets</h3>
          </div>
          <span className="daily-spin-ticket-count">{spinState?.tickets.length ?? 0} / 3</span>
        </div>
        <div className="daily-spin-ticket-list">
          {([10, 20, 30] as const).map((milestone) => {
            const color = MILESTONE_COLORS[milestone];
            const ticket = spinState?.tickets.find((item) => item.cycle_number === spinState.circuit.cycle_number && item.milestone === milestone);
            return (
              <div key={milestone} className={`daily-spin-ticket is-${color} ${ticket ? "has-ticket" : ""}`}>
                <div className="daily-spin-ticket-icon" aria-hidden="true"><span /></div>
                <div className="daily-spin-ticket-copy">
                  <strong>{color[0].toUpperCase() + color.slice(1)} ticket</strong>
                  <span>{ticket?.status === "redeemed" ? rewardDescription(ticket.reward_snapshot) : `Earned at day ${milestone}`}</span>
                </div>
                {ticket ? ticket.status === "available" ? (
                  <button className="daily-spin-redeem" onClick={() => openTicket(ticket)} disabled={busy} aria-label={`Open ${color} reward ticket`}>Open</button>
                ) : <span className="daily-spin-ticket-status">Redeemed</span> : <span className="daily-spin-ticket-status">{currentPosition >= milestone ? "Ready" : `${milestone - currentPosition} days`}</span>}
              </div>
            );
          })}
        </div>
        {(spinState?.tickets ?? []).filter((ticket) => ticket.status === "available" && ticket.cycle_number !== spinState?.circuit.cycle_number).length > 0 && (
          <div className="daily-spin-unclaimed">
            <span className="daily-spin-section-label">FROM PAST CIRCUITS</span>
            {(spinState?.tickets ?? []).filter((ticket) => ticket.status === "available" && ticket.cycle_number !== spinState?.circuit.cycle_number).map((ticket) => (
              <div className={`daily-spin-ticket is-${ticket.color} has-ticket`} key={ticket.id}>
                <div className="daily-spin-ticket-icon" aria-hidden="true"><span /></div>
                <div className="daily-spin-ticket-copy">
                  <strong>Cycle {ticket.cycle_number} · {ticket.color} ticket</strong>
                  <span>Milestone reward is ready to reveal</span>
                </div>
                <button className="daily-spin-redeem" onClick={() => openTicket(ticket)} disabled={busy} aria-label={`Open cycle ${ticket.cycle_number} ${ticket.color} ticket`}>Open</button>
              </div>
            ))}
          </div>
        )}
      </section>

      {(spinState?.history.length ?? 0) > 0 && (
        <details className="daily-spin-history">
          <summary>Past circuits <span>{spinState?.history.length} saved</span></summary>
          <div className="daily-spin-history-list">
            {spinState?.history.map((cycle) => (
              <div className="daily-spin-history-row" key={cycle.cycle_number}>
                <strong>Cycle {cycle.cycle_number}</strong>
                <span>{new Date(cycle.completed_at).toLocaleDateString()}</span>
                <small>{cycle.tickets.map((ticket) => rewardDescription(ticket.reward_snapshot)).join(" · ") || "No rewards"}</small>
              </div>
            ))}
          </div>
        </details>
      )}

      {errorMessage && (
        <div className="daily-spin-error" role="alert">
          <span>{errorMessage}</span>
          <button type="button" onClick={() => void handleRetry()} disabled={loading}>Retry</button>
        </div>
      )}

      {(selectedTicket || spinning || revealedReward) && (
        <div className="daily-spin-overlay" role="dialog" aria-modal="true" aria-label="Ticket reward" onClick={closeReveal}>
          <div className={`daily-spin-reveal ${spinning ? "is-spinning" : revealedReward ? "is-revealed" : "is-ticket-ready"}`} onClick={(event) => event.stopPropagation()}>
            <div className="daily-spin-orbit" aria-hidden="true"><i /><i /><i /><i /></div>
            {selectedTicket && !revealedReward && (
              <div className={`daily-spin-reveal-ticket is-${selectedTicket.color} ${spinning ? "is-spinning" : ""}`} aria-hidden="true">
                <span>OPUS DEVIA</span>
                <strong>✦</strong>
                <small>{selectedTicket.color.toUpperCase()} REWARD TICKET</small>
              </div>
            )}
            {revealedReward && <div className="daily-spin-reveal-icon" aria-hidden="true">✦</div>}
            <span className="daily-spin-kicker">{spinning ? "YOUR TICKET IS SPINNING" : revealedReward ? "REWARD UNLOCKED" : "TICKET UNLOCKED"}</span>
            <h3>{spinning ? "Let’s see what you earned…" : revealedReward ? rewardDescription(revealedReward) : "You’ve earned a reward ticket!"}</h3>
            {revealedReward ? (
              <>
                <p>{revealedReward.type === "xp" ? "XP added to your balance." : revealedReward.type === "characters" ? "Free mentor-message characters are ready to use." : revealedReward.type === "toll_free" ? "Your 5-day toll-free window starts now." : "Your XP multiplier is active for the next 24 hours."}</p>
                <button className="daily-spin-primary" onClick={closeReveal}>Continue</button>
              </>
            ) : spinning ? (
              <p>The reward is selected securely. We’ll reveal it as soon as your account confirms it.</p>
            ) : (
              <>
                {errorMessage && <p className="daily-spin-modal-error" role="alert">{errorMessage}</p>}
                <p>Your {selectedTicket?.color} ticket is ready. Spin to reveal your milestone reward.</p>
                <button className="daily-spin-primary" onClick={() => void handleSpinNow()} disabled={busy}>SPIN NOW</button>
              </>
            )}
          </div>
        </div>
      )}
    </article>
  );
}
