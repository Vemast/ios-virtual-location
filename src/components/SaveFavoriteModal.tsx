import { useEffect, useRef, useState } from 'react';

interface SaveFavoriteModalProps {
  initialName: string;
  onSave: (name: string) => void;
  onCancel: () => void;
}

export function SaveFavoriteModal({ initialName, onSave, onCancel }: SaveFavoriteModalProps) {
  const [name, setName] = useState(initialName);
  const inputRef = useRef<HTMLInputElement | null>(null);

  useEffect(() => {
    inputRef.current?.focus();
    inputRef.current?.select();
  }, []);

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-slate-950/45 p-4 backdrop-blur-[2px]"
      onClick={onCancel}
      role="dialog"
      aria-modal="true"
      aria-label="Save Place"
    >
      <form
        onSubmit={(e) => {
          e.preventDefault();
          onSave(name);
        }}
        onClick={(e) => e.stopPropagation()}
        className="w-full max-w-[320px] overflow-hidden rounded-[18px] bg-white/95 shadow-2xl backdrop-blur-xl"
      >
        <div className="px-5 pt-5 pb-4 text-center">
          <h3 className="text-[17px] font-bold text-slate-900">Save Place</h3>
          <p className="mt-1 text-[13px] leading-snug text-slate-500">
            Saved places let you lock with one tap—even without cell service.
          </p>
          <input
            ref={inputRef}
            type="text"
            value={name}
            onChange={(e) => setName(e.target.value)}
            placeholder="Name (e.g. Home, Office, Cafe)"
            className="mt-3.5 w-full rounded-xl border border-slate-200 bg-slate-50 px-3 py-2 text-[14.5px] text-slate-900 placeholder:text-slate-400 focus:border-blue-500 focus:bg-white focus:outline-none select-text"
          />
        </div>

        <div className="grid grid-cols-2 border-t border-slate-200 divide-x divide-slate-200">
          <button
            type="button"
            onClick={onCancel}
            className="py-3 text-[15px] font-medium text-slate-600 hover:bg-slate-50 cursor-pointer"
          >
            Cancel
          </button>
          <button
            type="submit"
            className="py-3 text-[15px] font-bold text-blue-600 hover:bg-blue-50/50 cursor-pointer"
          >
            Save
          </button>
        </div>
      </form>
    </div>
  );
}
