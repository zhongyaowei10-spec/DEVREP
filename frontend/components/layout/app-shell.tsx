"use client";

import { BookOpen, Boxes, ClipboardList, Database, FileText, GitBranch, Network, PanelsTopLeft, Play, Users, FlaskConical } from "lucide-react";
import Link from "next/link";
import { usePathname } from "next/navigation";

const workspaceLinks = [
  { href: "/knowledge", label: "项目知识", icon: BookOpen },
  { href: "/repos", label: "仓库管理", icon: GitBranch },
  { href: "/action-drafts", label: "操作草稿", icon: ClipboardList },
  { href: "/workflow-runs", label: "工作流运行", icon: Play },
  { href: "/workspaces", label: "团队工作区", icon: Users },
  { href: "/reports", label: "研发周报", icon: FileText },
  { href: "/code-graph", label: "代码图谱", icon: Network },
  { href: "/rag", label: "RAG 工作室", icon: Database },
  { href: "/evals", label: "评测", icon: FlaskConical }
];

export function WorkspaceBrand({ compact = false }: { compact?: boolean }) {
  return (
    <Link href="/" className="rd-brand" aria-label="RepoDesk 首页">
      <span className="rd-brand-mark"><PanelsTopLeft size={17} aria-hidden="true" /></span>
      {!compact && <span>RepoDesk</span>}
    </Link>
  );
}

export function WorkspaceLinks({ compact = false, includeOverview = false, includeKnowledge = true }: {
  compact?: boolean;
  includeOverview?: boolean;
  includeKnowledge?: boolean;
}) {
  const pathname = usePathname();
  const links = includeKnowledge ? workspaceLinks : workspaceLinks.filter(({ href }) => href !== "/knowledge");
  const items = includeOverview ? [{ href: "/", label: "仓库概览", icon: Boxes }, ...links] : links;
  return (
    <nav className="rd-nav" aria-label="项目功能">
      {items.map(({ href, label, icon: Icon }) => {
        const active = pathname === href || (href !== "/" && pathname.startsWith(href + "/"));
        return (
          <Link key={href} href={href} className="rd-nav-item" aria-current={active ? "page" : undefined} aria-label={label} title={compact ? label : undefined}>
            <Icon size={16} aria-hidden="true" />
            {!compact && <span>{label}</span>}
          </Link>
        );
      })}
    </nav>
  );
}

export function AppShell({ children }: { children: React.ReactNode }) {
  const pathname = usePathname();
  if (pathname === "/") return <main>{children}</main>;

  return (
    <div className="rd-page-shell">
      <aside className="rd-rail rd-page-rail">
        <WorkspaceBrand />
        <WorkspaceLinks includeOverview />
      </aside>
      <main className="rd-page-content">{children}</main>
    </div>
  );
}
