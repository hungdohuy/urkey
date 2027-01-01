/** Password generator (ux/screens.md §3.11). Values never leave the device. */
import { useCallback, useEffect, useState } from "react";
import { errorText, useApp } from "../app/context";
import type { Generated } from "../core/protocol";
import { RefreshIcon } from "../ui/icons";
import { Button, CheckPill, Copyable, CopyButton, CopyLabel, PassphraseText, PasswordText, Slider, Tabs, css, useCopyMark } from "../ui/kit";
import s from "./vault.module.css";

const KINDS = [
  { id: "random", label: "Random" },
  { id: "passphrase", label: "Passphrase" },
] as const;

const strength = (bits: number) => (bits < 40 ? "Weak" : bits < 60 ? "Fair" : bits < 90 ? "Strong" : "Excellent");

export function GeneratorPanel({ onUse }: { onUse?: (value: string) => void }) {
  const { call, toast } = useApp();
  const [mode, setMode] = useState<"random" | "passphrase">("random");
  const [length, setLength] = useState(20);
  const [digits, setDigits] = useState(true);
  const [symbols, setSymbols] = useState(true);
  const [lookalikes, setLookalikes] = useState(false);
  const [words, setWords] = useState(6);
  const [separator, setSeparator] = useState("-");
  const [capitalize, setCapitalize] = useState(false);
  const [out, setOut] = useState<Generated | null>(null);
  const copying = useCopyMark();
  const forgetCopy = copying.clear;

  const generate = useCallback(async () => {
    forgetCopy(); // it was about the value before
    try {
      setOut(
        mode === "random"
          ? await call("generatePassword", { length, digits, symbols, avoid_lookalikes: lookalikes })
          : await call("generatePassphrase", { words, separator, capitalize }),
      );
    } catch (e) {
      toast(errorText(e), "error");
    }
  }, [call, mode, length, digits, symbols, lookalikes, words, separator, capitalize, toast, forgetCopy]);

  useEffect(() => {
    void generate();
  }, [generate]);

  const bits = out?.bits ?? 0;
  const amount = (label: string, value: number, min: number, max: number, onChange: (v: number) => void) => (
    <div className={s.genAmount}>
      <div aria-hidden="true">
        <span>{label}</span>
        <strong>{value}</strong>
      </div>
      <Slider label={label} min={min} max={max} value={value} onChange={onChange} />
    </div>
  );
  return (
    <Copyable plain id="value" copy={copying} className={`${s.gen ?? ""} ${onUse === undefined ? "" : (s.genSmall ?? "")}`}>
      <Tabs label="Kind" items={KINDS} value={mode} onChange={setMode} />
      <div className={`${s.genCard ?? ""} ${css.lit ?? ""} ${copying.mark?.on === true ? (css.litOn ?? "") : ""}`}>
        <div className={s.genValue}>
          <span data-testid="generated">{out === null ? "…" : mode === "passphrase" ? <PassphraseText value={out.value} /> : <PasswordText value={out.value} roll />}</span>
          {onUse !== undefined && out !== null && <CopyButton label="Password" getValue={() => Promise.resolve(out.value)} />}
        </div>
        <div className={css.meter} aria-hidden="true">
          <div className={css.meterFill} style={{ width: `${String(Math.min(100, (bits / 128) * 100))}%`, background: bits < 40 ? "var(--danger)" : bits < 60 ? "var(--warn)" : "var(--accent)" }} />
        </div>
        <div className={s.genStrength}>
          <CopyLabel id="value" copy={copying}>
            {out === null ? "…" : strength(bits)}
          </CopyLabel>
          <span className={css.hint}>About {out === null ? "…" : Math.round(bits)} bits</span>
        </div>
      </div>
      <div className={s.genActions}>
        <Button className={css.wide} onClick={() => void generate()}>
          <RefreshIcon size={16} aria-hidden="true" /> Make another
        </Button>
        {out !== null &&
          (onUse === undefined ? (
            <CopyButton text="Copy" label="Password" getValue={() => Promise.resolve(out.value)} />
          ) : (
            <Button variant="primary" className={css.wide} onClick={() => onUse(out.value)}>
              Use this password
            </Button>
          ))}
      </div>
      {mode === "random" ? amount("Length", length, 8, 64, setLength) : amount("Words", words, 4, 10, setWords)}
      <div className={s.genOptions}>
        {mode === "random" ? (
          <>
            <CheckPill label="Digits" checked={digits} onChange={setDigits} />
            <CheckPill label="Symbols" checked={symbols} onChange={setSymbols} />
            <CheckPill label="Avoid look-alikes" checked={lookalikes} onChange={setLookalikes} />
          </>
        ) : (
          <>
            <CheckPill label="Capitalize" checked={capitalize} onChange={setCapitalize} />
            <label className={s.genSeparator}>
              Separator
              <select className={s.select} value={separator} onChange={(e) => setSeparator(e.target.value)}>
                <option value="-">-</option>
                <option value=" ">space</option>
                <option value=".">.</option>
                <option value="_">_</option>
              </select>
            </label>
          </>
        )}
      </div>
    </Copyable>
  );
}

export function GeneratorPage() {
  return (
    <div className={s.genPage}>
      <h1 className={css.visuallyHidden}>Password generator</h1>
      <GeneratorPanel />
    </div>
  );
}
