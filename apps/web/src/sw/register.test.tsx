import { act, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { registerServiceWorker, useWaitingUpdate } from "./register";
import { UpdateNotice } from "./UpdateNotice";

const worker = { state: "installed", postMessage: vi.fn() };

function Banner() {
  const update = useWaitingUpdate();
  return update === null ? null : <UpdateNotice update={update} />;
}

beforeEach(() => {
  vi.useFakeTimers();
  vi.stubEnv("PROD", true);
  vi.stubGlobal("fetch", () => Promise.resolve(new Response(JSON.stringify({ hash: "2".repeat(64) }))));
  const container = Object.assign(new EventTarget(), { controller: {}, register: () => Promise.resolve(Object.assign(new EventTarget(), { waiting: worker })) });
  Object.defineProperty(navigator, "serviceWorker", { value: container, configurable: true });
  worker.state = "installed";
  worker.postMessage.mockClear();
});
afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllEnvs();
  vi.unstubAllGlobals();
  Reflect.deleteProperty(navigator, "serviceWorker");
});

const click = async () => {
  render(<Banner />);
  registerServiceWorker();
  await act(() => vi.advanceTimersByTimeAsync(10));
  fireEvent.click(screen.getByRole("button", { name: "Update now" }));
  expect(worker.postMessage.mock.calls).toEqual([["activate-update"]]);
  expect(screen.getByRole("button", { name: "Updating…" })).toBeDisabled();
};

it("says how to finish when the browser keeps the old release", async () => {
  await click();
  await act(() => vi.advanceTimersByTimeAsync(3000));
  expect(screen.getByText("close every UrKey tab and window")).toBeInTheDocument();
  expect(screen.queryByRole("button")).toBeNull();
});

it("says nothing more when the browser switches", async () => {
  await click();
  worker.state = "activated";
  await act(() => vi.advanceTimersByTimeAsync(3000));
  expect(screen.queryByText("close every UrKey tab and window")).toBeNull();
});
