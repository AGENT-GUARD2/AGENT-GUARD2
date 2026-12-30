import { Menu } from "@base-ui/react/menu";
import { useState, type ComponentProps, type ReactNode } from "react";
import {
  GlassPopupAnchor,
  GlassPopupSurface,
  useGlassPopup,
} from "./liquid-glass/glass-popup";

type Props = {
  trigger: ReactNode;
  children: ReactNode;
  triggerClassName: string;
  label: string;
  side?: ComponentProps<typeof Menu.Positioner>["side"];
};

export function FloatingMenu({
  trigger,
  children,
  triggerClassName,
  label,
  side = "bottom",
}: Props) {
  const popup = useGlassPopup({
    opening: "grow",
    tempo: "quick",
    instant: true,
  });
  const [activated, setActivated] = useState(false);
  return (
    <Menu.Root
      onOpenChange={(open) => {
        if (open) setActivated(true);
      }}
    >
      <Menu.Trigger
        data-glass-host=""
        className={triggerClassName}
        aria-label={label}
        title={label}
      >
        {activated && <GlassPopupAnchor popup={popup} />}
        <span className="floating-menu-label">{trigger}</span>
      </Menu.Trigger>
      <Menu.Portal>
        <Menu.Positioner
          className="conversation-menu-positioner"
          side={side}
          sideOffset={8}
          align="end"
        >
          <Menu.Popup
            data-glass-popup=""
            data-glass-skip=""
            className="conversation-menu"
          >
            <GlassPopupSurface popup={popup} />
            <div data-glass-list="">{children}</div>
          </Menu.Popup>
        </Menu.Positioner>
      </Menu.Portal>
    </Menu.Root>
  );
}
