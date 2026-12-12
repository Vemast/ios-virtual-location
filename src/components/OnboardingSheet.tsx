import React, { useEffect, useRef, useState } from 'react';
import {
  Check,
  CheckCircle2,
  Copy,
  Download,
  FilePlus2,
  Link2,
  Navigation,
  Shield,
} from 'lucide-react';
import { usePinLockStore } from '../store';
import { SheetModal } from './SheetModal';

interface OnboardingSheetProps {
  onClose: () => void;
}

function StepCard({
  number,
  title,
  subtitle,
  isComplete,
  statusLabel,
  children,
}: {
  number: number;
  title: string;
  subtitle: string;
  isComplete: boolean | null;
  statusLabel: string;
  children: React.ReactNode;
}) {
  const badgeClasses =
    isComplete === true
      ? { circle: 'bg-emerald-600', pill: 'bg-emerald-500/15 text-emerald-700' }
      : isComplete === false
        ? { circle: 'bg-amber-500', pill: 'bg-amber-500/15 text-amber-700' }
        : { circle: 'bg-blue-600', pill: 'bg-blue-500/15 text-blue-700' };

  return (
    <div className="flex flex-col gap-3 rounded-[16px] bg-white p-4 shadow-xs">
      <div className="flex items-center gap-3">
        <span
          className={`flex h-7 w-7 shrink-0 items-center justify-center rounded-full text-[14px] font-bold text-white ${badgeClasses.circle}`}
        >
          {number}
        </span>
        <h3 className="flex-1 text-[16px] font-bold text-slate-900">{title}</h3>
        <span
          className={`shrink-0 rounded-full px-2.5 py-1 text-[11.5px] font-bold ${badgeClasses.pill}`}
        >
          {statusLabel}
        </span>
      </div>

      <p className="text-[13.5px] leading-relaxed text-slate-600">{subtitle}</p>

      <div>{children}</div>
    </div>
  );
}

export function OnboardingSheet({ onClose }: OnboardingSheetProps) {
  const store = usePinLockStore();
  const fileInputRef = useRef<HTMLInputElement | null>(null);
  const [copiedConfig, setCopiedConfig] = useState(false);
  const resetTimerRef = useRef<number | null>(null);

  useEffect(() => {
    return () => {
      if (resetTimerRef.current !== null) window.clearTimeout(resetTimerRef.current);
    };
  }, []);

  const alwaysLocationGranted = store.locationAuthStatus === 'authorizedAlways';

  return (
    <SheetModal
      title="Quick Setup"
      onClose={() => {
        store.markOnboardingSeen();
        onClose();
      }}
      leftAction={
        <button
          type="button"
          onClick={() => {
            store.markOnboardingSeen();
            onClose();
          }}
          className="text-[15px] font-medium text-blue-600 hover:text-blue-700 cursor-pointer"
        >
          Skip
        </button>
      }
      footer={
        <button
          type="button"
          onClick={() => {
            store.markOnboardingSeen();
            onClose();
          }}
          className={`inline-flex min-h-[44px] w-full items-center justify-center rounded-[14px] px-4 text-[15.5px] font-semibold text-white shadow-sm transition-colors cursor-pointer ${
            store.isReadyToLock
              ? 'bg-emerald-600 hover:bg-emerald-700'
              : 'bg-blue-600 hover:bg-blue-700'
          }`}
        >
          {store.isReadyToLock ? 'Start Using PinLock' : 'Done for Now'}
        </button>
      }
    >
      <div className="flex flex-col gap-4 p-4">
        <div className="rounded-[20px] bg-blue-500/10 p-4">
          <div className="flex items-center gap-2 text-[19px] font-bold text-slate-900">
            <Shield className="h-5 w-5 text-blue-600" />
            <span>Pin Your Location Anywhere</span>
          </div>
          <p className="mt-1.5 text-[13.5px] leading-relaxed text-slate-600">
            Set up these 3 items once and your iPhone can stay pinned anywhere—even offline or
            underground—until you tap Reset.
          </p>
        </div>

        <input
          ref={fileInputRef}
          type="file"
          accept=".rppairing,.plist,.mobiledevicepairing,*/*"
          className="hidden"
          onChange={(e) => {
            const file = e.target.files?.[0];
            if (file) {
              void store.importPairingFile(file);
            }
            e.target.value = '';
          }}
        />

        <StepCard
          number={1}
          title="Add Pairing File"
          subtitle="Import the PinLock.rppairing file sent from your PC."
          isComplete={store.isReadyToLock}
          statusLabel={store.isReadyToLock ? 'Paired' : 'Required'}
        >
          <div className="flex flex-col gap-2">
            <button
              type="button"
              onClick={() => fileInputRef.current?.click()}
              className={`inline-flex min-h-[44px] w-full items-center justify-center gap-2 rounded-xl px-4 text-[14.5px] font-semibold text-white transition-colors cursor-pointer ${
                store.isReadyToLock
                  ? 'bg-emerald-600 hover:bg-emerald-700'
                  : 'bg-blue-600 hover:bg-blue-700'
              }`}
            >
              <FilePlus2 className="h-4 w-4" />
              <span>
                {store.isReadyToLock ? 'Replace Pairing File' : 'Choose PinLock.rppairing'}
              </span>
            </button>

            {!store.isReadyToLock && (
              <button
                type="button"
                onClick={() => store.pairOnDevice()}
                className="inline-flex min-h-[42px] w-full items-center justify-center gap-2 rounded-xl bg-slate-900/6 px-4 text-[14px] font-semibold text-blue-600 hover:bg-slate-900/10 cursor-pointer"
              >
                <Link2 className="h-4 w-4" />
                <span>Pair Directly (Simulated Device)</span>
              </button>
            )}
          </div>
        </StepCard>

        <StepCard
          number={2}
          title="Turn On WireGuard"
          subtitle="Export PinLock.conf to the WireGuard app and switch it ON. No data ever leaves your phone."
          isComplete={null}
          statusLabel="On-Device VPN"
        >
          <div className="flex flex-col gap-2">
            <button
              type="button"
              onClick={() => store.downloadWgConfig()}
              className="inline-flex min-h-[44px] w-full items-center justify-center gap-2 rounded-xl bg-blue-600 px-4 text-[14.5px] font-semibold text-white hover:bg-blue-700 cursor-pointer"
            >
              <Download className="h-4 w-4" />
              <span>Download PinLock.conf for WireGuard</span>
            </button>

            <button
              type="button"
              onClick={() => {
                if (resetTimerRef.current !== null) window.clearTimeout(resetTimerRef.current);
                void store.copyWgConfig();
                setCopiedConfig(true);
                resetTimerRef.current = window.setTimeout(() => setCopiedConfig(false), 2000);
              }}
              className={`inline-flex min-h-[42px] w-full items-center justify-center gap-2 rounded-xl px-4 text-[14px] font-semibold transition-colors cursor-pointer ${
                copiedConfig
                  ? 'bg-emerald-500/15 text-emerald-700'
                  : 'bg-slate-900/6 text-slate-700 hover:bg-slate-900/10'
              }`}
            >
              {copiedConfig ? <Check className="h-4 w-4" /> : <Copy className="h-4 w-4" />}
              <span>{copiedConfig ? 'Config Copied' : 'Copy Config Instead'}</span>
            </button>
          </div>
        </StepCard>

        <StepCard
          number={3}
          title="Allow 'Always' Location"
          subtitle="Stops iOS from dropping your pin when you lock the screen or switch apps."
          isComplete={alwaysLocationGranted}
          statusLabel={alwaysLocationGranted ? 'Always On' : 'Recommended'}
        >
          {alwaysLocationGranted ? (
            <div className="flex items-center gap-2 text-[14px] font-bold text-emerald-600">
              <CheckCircle2 className="h-4.5 w-4.5" />
              <span>Background permission enabled</span>
            </div>
          ) : (
            <button
              type="button"
              onClick={() => store.requestLocationPermission()}
              className="inline-flex min-h-[42px] w-full items-center justify-center gap-2 rounded-xl bg-slate-900/6 px-4 text-[14px] font-semibold text-blue-600 hover:bg-slate-900/10 cursor-pointer"
            >
              <Navigation className="h-4 w-4" />
              <span>Allow Location Access</span>
            </button>
          )}
        </StepCard>
      </div>
    </SheetModal>
  );
}
