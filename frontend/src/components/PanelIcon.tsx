export default function PanelIcon({ open }: { open: boolean }) {
  return (
    <svg viewBox="0 0 24 24" fill="none" aria-hidden="true">
      <rect
        x="3"
        y="4.5"
        width="18"
        height="15"
        rx="4"
        stroke="currentColor"
        strokeWidth="1.5"
      />
      <path d="M9 5v14" stroke="currentColor" strokeWidth="1.5" />
      <rect
        className="panel-icon-fill"
        x="4.5"
        y="6"
        width="3"
        height="12"
        rx="1.5"
        fill="currentColor"
        opacity={open ? ".5" : ".12"}
      />
      <path
        d="M12.5 9h5M12.5 12h3"
        stroke="currentColor"
        strokeWidth="1.5"
        strokeLinecap="round"
      />
    </svg>
  );
}
