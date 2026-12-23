import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { analyze } from '../src/analyzer.js';
import { analyzeFiles, examples, viteDeps } from './support.js';

describe('screens and routes', () => {
  it('Next.js App Router pages become screens, with route groups dropped', () => {
    const r = analyzeFiles({
      'app/page.tsx': 'export default function HomePage() { return <div/>; }',
      'app/(shop)/products/[id]/page.tsx': 'export default function Page() { return <div/>; }',
      'app/cart/page.tsx': 'export default function Page() { return <div/>; }',
      'app/layout.tsx': 'export default function RootLayout({ children }: any) { return children; }',
    });
    expect(r.framework).toBe('nextjs');
    expect(r.routes.map((x) => [x.path, x.destination_screen]).sort()).toEqual([
      ['/', 'HomePage'],
      ['/cart', 'CartPage'],
      ['/products/[id]', 'ProductsDetailPage'],
    ]);
    expect(r.screens.every((s) => s.reasons[0].code === 'page_file')).toBe(true);
  });

  it('Next.js Pages Router files become screens; _app and api do not', () => {
    const r = analyzeFiles({
      'pages/index.tsx': 'export default function Home() { return <div/>; }',
      'pages/blog/[slug].tsx': 'export default function Post() { return <div/>; }',
      'pages/_app.tsx': 'export default function App() { return <div/>; }',
      'pages/api/order.ts': 'export default function handler() {}',
    });
    expect(r.routes.map((x) => [x.path, x.destination_screen]).sort()).toEqual([
      ['/', 'Home'],
      ['/blog/[slug]', 'Post'],
    ]);
  });

  it('React Router <Route> elements, nested, and route objects', () => {
    const r = analyzeFiles(
      {
        'src/App.tsx': `
import { Routes, Route } from 'react-router-dom';
import { Home } from './Home';
function Shop() { return null; }
function Item() { return null; }
export function App() {
  return <Routes>
    <Route path="/" element={<Home />} />
    <Route path="/shop" element={<Shop />}>
      <Route path=":id" element={<Item />} />
    </Route>
  </Routes>;
}`,
        'src/Home.tsx': 'export function Home() { return <div/>; }',
        'src/router.tsx': `
import { createBrowserRouter } from 'react-router-dom';
function Settings() { return null; }
export const router = createBrowserRouter([{ path: '/settings', element: <Settings /> }]);`,
      },
      viteDeps,
    );
    expect(r.framework).toBe('react-router');
    expect(r.routes.map((x) => [x.path, x.destination_screen]).sort()).toEqual([
      ['/', 'Home'],
      ['/settings', 'Settings'],
      ['/shop', 'Shop'],
      ['/shop/:id', 'Item'],
    ]);
  });

  it('a component used by exactly one screen belongs to it', () => {
    const r = analyzeFiles({
      'app/page.tsx': `import { Card } from '@/components/Card';
export default function HomePage() { return <Card />; }`,
      'app/about/page.tsx': `import { Shared } from '@/components/Shared';
export default function AboutPage() { return <Shared />; }`,
      'app/help/page.tsx': `import { Shared } from '@/components/Shared';
export default function HelpPage() { return <Shared />; }`,
      'components/Card.tsx': `export function Card() { return <button onClick={() => save()}>Save</button>; }
declare function save(): void;`,
      'components/Shared.tsx': `export function Shared() { return <button onClick={() => save()}>Go</button>; }
declare function save(): void;`,
    });
    const screenOf = (label: string) => r.interactions.find((i) => i.label === label)?.screen;
    expect(screenOf('Save')).toBe('HomePage');
    expect(screenOf('Go')).toBeNull();
  });
});

describe('navigation', () => {
  const files = {
    'app/page.tsx': `'use client';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
export default function HomePage() {
  const router = useRouter();
  const id = 'p1';
  return <>
    <Link href="/cart">Cart</Link>
    <button onClick={() => router.push(\`/products/\${id}\`)}>Open</button>
    <button onClick={() => router.back()}>Back</button>
    <button onClick={() => router.push(somewhere())}>Away</button>
  </>;
}
declare function somewhere(): string;`,
    'app/cart/page.tsx': 'export default function CartPage() { return null; }',
    'app/products/[id]/page.tsx': 'export default function ProductPage() { return null; }',
  };

  it('links and router calls resolve against the route table', () => {
    const r = analyzeFiles(files);
    const byMethod = r.navigation.map((n) => [n.navigation_method, n.action, n.destination_screen, n.destination_status]);
    expect(byMethod).toEqual([
      ['<Link>', 'push', 'CartPage', 'resolved'],
      ['router.push', 'push', 'ProductPage', 'resolved'],
      ['router.back', 'pop', null, 'not_applicable'],
      ['router.push', 'push', null, 'unresolved'],
    ]);
    expect(r.navigation[1].confidence).toBe('medium');
    expect(r.unresolved.map((u) => u.kind)).toEqual(['navigation_target']);
  });

  it('buttons that only navigate are marked so', () => {
    const r = analyzeFiles(files);
    const open = r.interactions.find((i) => i.label === 'Open')!;
    expect(open.only_navigates).toBe(true);
    expect(open.navigates_forward).toBe(true);
    expect(open.performs_work).toBe(false);
  });

  it('React Router navigate() and navigate(-1)', () => {
    const r = analyzeFiles(
      {
        'src/App.tsx': `
import { Route, Routes, useNavigate } from 'react-router-dom';
function Cart() { return null; }
export function App() {
  const navigate = useNavigate();
  return <>
    <Routes><Route path="/cart" element={<Cart />} /></Routes>
    <button onClick={() => navigate('/cart')}>Go</button>
    <button onClick={() => navigate(-1)}>Back</button>
  </>;
}`,
      },
      viteDeps,
    );
    expect(r.navigation.map((n) => [n.action, n.destination_screen])).toEqual([
      ['push', 'Cart'],
      ['pop', null],
    ]);
  });
});

describe('interactions', () => {
  it('clicks, double clicks, toggles, selects and forms; not text inputs or plumbing', () => {
    const r = analyzeFiles({
      'app/page.tsx': `'use client';
export default function HomePage() {
  return <form onSubmit={(e) => { e.preventDefault(); send(); }}>
    <div onDoubleClick={() => like()}>Banner</div>
    <label><input type="checkbox" onChange={(e) => set(e.target.checked)} /> Only in stock</label>
    <label>Sort <select onChange={(e) => set(e.target.value)}><option>A</option></select></label>
    <input type="text" onChange={(e) => set(e.target.value)} />
    <div onClick={(e) => e.stopPropagation()}>x</div>
    <button onClick={() => send()}>Send</button>
  </form>;
}
declare function send(): void; declare function like(): void; declare function set(x: unknown): void;`,
    });
    expect(r.interactions.map((i) => [i.widget_type, i.callback, i.label])).toEqual([
      ['form', 'onSubmit', null],
      ['div', 'onDoubleClick', 'Banner'],
      ['checkbox', 'onChange', 'Only in stock'],
      ['select', 'onChange', 'Sort'],
      ['button', 'onClick', 'Send'],
    ]);
  });

  it('component handler props are interactions at the call site; forwarding inside is marked', () => {
    const r = analyzeFiles({
      'app/page.tsx': `'use client';
import { Card } from '@/components/Card';
export default function HomePage() {
  return <Card onFavorite={() => toggle()} onOpenChange={() => {}} onMouseEnter={() => {}} />;
}
declare function toggle(): void;`,
      'components/Card.tsx': `export function Card({ onFavorite }: { onFavorite: () => void; onOpenChange?: () => void; onMouseEnter?: () => void }) {
  return <button aria-label="Favorite" onClick={onFavorite}>♥</button>;
}`,
    });
    const card = r.interactions.filter((i) => i.widget_type === 'Card');
    expect(card.map((i) => i.callback)).toEqual(['onFavorite']);
    expect(card[0].confidence).toBe('medium');
    const inner = r.interactions.find((i) => i.widget_type === 'button')!;
    expect(inner.forwards_callback).toBe(true);
    expect(inner.label).toBe('Favorite');
  });

  it('labels: static text, a computed label hint, an icon', () => {
    const r = analyzeFiles({
      'app/page.tsx': `'use client';
import { Heart } from 'lucide-react';
export default function HomePage({ total, ok }: { total: number; ok: boolean }) {
  return <>
    <button onClick={() => pay()}>Checkout · \${total}</button>
    <button onClick={() => add()}>{ok ? 'Add to cart' : 'Sold out'}</button>
    <button onClick={() => fav()}><Heart /></button>
  </>;
}
declare function pay(): void; declare function add(): void; declare function fav(): void;`,
    });
    expect(r.interactions.map((i) => [i.label, i.label_hint, i.icon])).toEqual([
      [null, 'Checkout', null],
      [null, 'Add to cart', null],
      [null, null, 'heart'],
    ]);
  });

  it('work before navigating is flagged (Place order)', () => {
    const r = analyzeFiles({
      'app/page.tsx': `'use client';
import { useRouter } from 'next/navigation';
export default function CartPage() {
  const router = useRouter();
  async function confirm() { await placeOrder(); router.push('/'); }
  return <button onClick={confirm}>Place order</button>;
}
declare function placeOrder(): Promise<void>;`,
    });
    const i = r.interactions[0];
    expect(i.callback_kind).toBe('reference');
    expect(i.navigates_forward).toBe(true);
    expect(i.performs_work).toBe(true);
  });
});

describe('lists', () => {
  it('reads the item type and the fields shown, through a child component', () => {
    const r = analyzeFiles({
      'lib/catalog.ts': 'export type Product = { id: string; name: string; price: number; inStock: boolean };',
      'app/page.tsx': `'use client';
import type { Product } from '@/lib/catalog';
import { Card } from '@/components/Card';
export default function HomePage({ products }: { products: Product[] }) {
  return <ul>{products.map((product) => <Card key={product.id} product={product} onOpen={() => open(product.id)} />)}</ul>;
}
declare function open(id: string): void;`,
      'components/Card.tsx': `import type { Product } from '@/lib/catalog';
export function Card({ product }: { product: Product; onOpen: () => void }) {
  return <div><h3>{product.name}</h3><p>{product.price.toFixed(2)}</p></div>;
}`,
    });
    const list = r.dynamic_components[0];
    expect(list.collection_expression).toBe('products');
    expect(list.item_type).toBe('Product');
    expect(list.item_variable).toBe('product');
    const fields = list.item_fields.map((f) => [f.expression, f.displayed, f.declared_type, f.via]);
    expect(fields).toHaveLength(3);
    expect(fields).toEqual(
      expect.arrayContaining([
        ['product.id', false, 'string', null],
        ['product.name', true, 'string', 'Card'],
        ['product.price', true, 'number', 'Card'],
      ]),
    );
    expect(list.interaction_ids).toHaveLength(1);
    expect(r.interactions[0].dynamic_component_id).toBe(list.id);
  });

  it('a Link inside a list is an item selection', () => {
    const r = analyzeFiles({
      'app/page.tsx': `import Link from 'next/link';
export default function HomePage({ items }: { items: { id: string; name: string }[] }) {
  return <>{items.map((item) => <Link key={item.id} href={\`/items/\${item.id}\`}>{item.name}</Link>)}</>;
}`,
    });
    expect(r.interactions).toHaveLength(1);
    expect(r.interactions[0].dynamic_component_id).not.toBeNull();
    expect(r.interactions[0].navigates_forward).toBe(true);
  });
});

describe('tracking calls', () => {
  it('pathwise.track and track from pathwise-web, linked to their handler', () => {
    const r = analyzeFiles({
      'app/page.tsx': `'use client';
import pathwise, { track } from 'pathwise-web';
export default function HomePage({ product, qty }: { product: { id: string; price: number }; qty: number }) {
  return <>
    <button onClick={() => pathwise.track('add_to_cart', { product_id: product.id, price: product.price, quantity: qty, gift: false })}>Add</button>
    <button onClick={() => track(name(), { ...extra })}>Other</button>
  </>;
}
declare function name(): string; declare const extra: object;`,
    });
    expect(r.tracking_calls.map((t) => t.event_name)).toEqual(['add_to_cart', null]);
    const [first, second] = r.tracking_calls;
    expect(first.property_types).toEqual({ product_id: 'string', price: 'number', quantity: 'number', gift: 'boolean' });
    expect(first.property_expressions.product_id).toBe('product.id');
    expect(first.interaction_id).toBe(r.interactions[0].id);
    expect(r.interactions[0].tracking_call_ids).toEqual([first.id]);
    expect(second.properties_analyzed).toBe(false);
    expect(r.unresolved.map((u) => u.kind)).toEqual(['event_name']);
  });

  it('a track function from another package is not a tracking call', () => {
    const r = analyzeFiles({
      'app/page.tsx': `import { track } from 'other-analytics';
export default function HomePage() { return <button onClick={() => track('x')}>X</button>; }`,
    });
    expect(r.tracking_calls).toEqual([]);
  });
});

describe('the sample shops', () => {
  for (const app of ['next-shop', 'vite-shop']) {
    it(`${app}: three screens, every link resolved, key actions found`, () => {
      const r = analyze(path.join(examples, app));
      expect(r.screens.map((s) => s.class_name).sort()).toEqual(['CartPage', 'HomePage', 'ProductPage']);
      expect(r.navigation.filter((n) => n.destination_status === 'unresolved')).toEqual([]);
      const labels = r.interactions.map((i) => i.label ?? i.label_hint);
      expect(labels).toEqual(expect.arrayContaining(['Place order', 'Add to cart', 'Reset filters', 'Only in stock', 'Sort']));
      const placeOrder = r.interactions.find((i) => i.label === 'Place order')!;
      expect(placeOrder.performs_work).toBe(true);
      const list = r.dynamic_components.find((d) => d.collection_expression === 'visibleProducts')!;
      expect(list.item_type).toBe('Product');
      expect(r.summary.files_with_problems).toBe(0);
    });
  }

  it('the output is the same on every run', () => {
    const a = JSON.stringify(analyze(path.join(examples, 'next-shop')));
    const b = JSON.stringify(analyze(path.join(examples, 'next-shop')));
    expect(a).toBe(b);
  });
});

describe('errors', () => {
  it('a folder without React is refused', () => {
    expect(() => analyzeFiles({}, { express: '^5' })).toThrow(/not a React app/);
  });
});
