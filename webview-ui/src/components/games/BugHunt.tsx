import { useCallback, useEffect, useRef, useState } from 'react';
import { Bug, RotateCcw, Trophy } from 'lucide-react';
import { sound } from '../../utils/sound';

interface Props {
  paused: boolean;
  onFinish: (score: number, xp: number, meta?: { bestStreak?: number; eloDelta?: number }) => void;
}

interface HuntPuzzle {
  before: string;
  after: string;
  broken: string;
  fix: string;
  hint: string;
}

const PUZZLES: HuntPuzzle[] = [
  { before: 'const total = items.', broken: 'lenght', fix: 'length', after: ';', hint: 'Array property' },
  { before: 'if (isReady', broken: '=', fix: '===', after: ' true) {', hint: 'Strict comparison' },
  { before: 'for (let i = 0; i ', broken: '>', fix: '<', after: ' list.length; i++) {', hint: 'Loop boundary' },
  { before: 'const name = user.', broken: 'naem', fix: 'name', after: ';', hint: 'Object field' },
  { before: 'return promise.', broken: 'than', fix: 'then', after: '(handleResult);', hint: 'Promise method' },
  { before: 'const next = [...items', broken: ')', fix: ']', after: ';', hint: 'Close the spread' },
  { before: 'function save(', broken: '[', fix: '{', after: ' value) {', hint: 'Parameter syntax' },
  { before: 'const active = flags.', broken: 'incldues', fix: 'includes', after: '("beta");', hint: 'Array method' },
];

const ROUND_SECONDS = 45;

export function BugHunt({ paused, onFinish }: Props) {
  const [order, setOrder] = useState<number[]>(() => shuffle());
  const [round, setRound] = useState(0);
  const [seconds, setSeconds] = useState(ROUND_SECONDS);
  const [score, setScore] = useState(0);
  const [streak, setStreak] = useState(0);
  const [status, setStatus] = useState<'playing' | 'correct' | 'wrong' | 'finished'>('playing');
  const finishedRef = useRef(false);
  const puzzle = PUZZLES[order[round % order.length]];

  const finish = useCallback(() => {
    if (finishedRef.current) return;
    finishedRef.current = true;
    setStatus('finished');
    sound.gameOver();
    onFinish(score, Math.max(5, Math.floor(score / 12)), { bestStreak: streak, eloDelta: Math.floor(score / 35) });
  }, [onFinish, score, streak]);

  useEffect(() => {
    if (paused || status === 'finished') return;
    const timer = window.setInterval(() => {
      setSeconds((value) => {
        if (value <= 1) {
          window.setTimeout(finish, 0);
          return 0;
        }
        return value - 1;
      });
    }, 1000);
    return () => window.clearInterval(timer);
  }, [paused, status, finish]);

  const nextRound = useCallback(() => {
    setRound((value) => value + 1);
    setStatus('playing');
  }, []);

  const choose = (choice: string) => {
    if (paused || status !== 'playing') return;
    if (choice === puzzle.fix) {
      const nextStreak = streak + 1;
      const points = 100 + Math.min(100, nextStreak * 20) + seconds * 2;
      setStreak(nextStreak);
      setScore((value) => value + points);
      setStatus('correct');
      sound.correct(nextStreak);
    } else {
      setStreak(0);
      setStatus('wrong');
      sound.wrong();
    }
    window.setTimeout(nextRound, 550);
  };

  const restart = () => {
    setOrder(shuffle());
    setRound(0);
    setSeconds(ROUND_SECONDS);
    setScore(0);
    setStreak(0);
    setStatus('playing');
    finishedRef.current = false;
  };

  if (status === 'finished') {
    return (
      <div className="brain-arena bug-hunt-finish">
        <Trophy size={34} />
        <h3>Debug session complete</h3>
        <p>You fixed {round} snippet{round === 1 ? '' : 's'} and scored <strong>{score}</strong>.</p>
        <button type="button" className="primary-btn" onClick={restart}><RotateCcw size={16} /> Hunt again</button>
      </div>
    );
  }

  return (
    <div className="brain-arena bug-hunt">
      <div className="game-hud bug-hunt-hud">
        <div className="hud-metric"><span className="k">Time</span><span className="v tabular" style={{ color: seconds <= 10 ? 'var(--accent-rose)' : 'var(--accent-cyan)' }}>{seconds}s</span></div>
        <div className="hud-metric"><span className="k">Score</span><span className="v tabular">{score}</span></div>
        <div className="hud-metric"><span className="k">Streak</span><span className="v tabular" style={{ color: 'var(--accent-amber)' }}>×{streak}</span></div>
      </div>
      <div className="timer-track"><div className={`timer-fill ${seconds <= 10 ? 'low' : ''}`} style={{ width: `${(seconds / ROUND_SECONDS) * 100}%` }} /></div>
      <div className={`bug-card ${status}`}>
        <div className="bug-card-heading"><Bug size={17} /> <span>Locate the bug</span></div>
        <p>Which highlighted text fixes this line?</p>
        <code className="bug-code"><span>{puzzle.before}</span><span className="bug-token">{puzzle.broken}</span><span>{puzzle.after}</span></code>
        <span className="bug-hint">Hint: {puzzle.hint}</span>
        <div className="bug-choices">
          {(round % 2 === 0 ? [puzzle.fix, puzzle.broken] : [puzzle.broken, puzzle.fix]).map((choice) => (
            <button type="button" key={choice} disabled={status !== 'playing' || paused} onClick={() => choose(choice)}>{choice}</button>
          ))}
        </div>
      </div>
    </div>
  );
}

function shuffle(): number[] {
  return PUZZLES.map((_, index) => index).sort(() => Math.random() - 0.5);
}
