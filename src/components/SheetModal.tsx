import React, { useEffect } from 'react';

interface SheetModalProps {
  title: string;
  leftAction?: React.ReactNode;
  rightAction?: React.ReactNode;
  footer?: React.ReactNode;
  onClose: () => void;
  children: React.ReactNode;
}

export function SheetModal({
  title,
  leftAction,
  rightAction,
  footer,
  onClose,
  children,
}: SheetModalProps) {
  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape') onClose();
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [onClose]);

  return (
    <div
      className="fixed inset-0 z-50 flex items-end justify-center bg-slate-950/40 backdrop-blur-[2px] sm:items-center sm:p-4"
      onClick={onClose}
      role="dialog"
      aria-modal="true"
      aria-label={title}
    >
      <div
        className="flex max-h-[88vh] w-full max-w-[500px] flex-col overflow-hidden rounded-t-[24px] bg-[#f2f2f7] shadow-2xl sm:rounded-[24px]"
        onClick={(e) => e.stopPropagation()}
      >
        <div className="flex min-h-[54px] shrink-0 items-center justify-between border-b border-slate-900/10 bg-white/85 px-4 backdrop-blur-md">
          <div className="flex min-w-[68px] items-center justify-start">{leftAction}</div>
          <h2 className="truncate text-[16px] font-semibold text-slate-900">{title}</h2>
          <div className="flex min-w-[68px] items-center justify-end">{rightAction}</div>
        </div>

        <div className="flex-1 overflow-y-auto">{children}</div>

        {footer && (
          <div className="shrink-0 border-t border-slate-900/10 bg-white/85 p-4 backdrop-blur-md">
            {footer}
          </div>
        )}
      </div>
    </div>
  );
}
