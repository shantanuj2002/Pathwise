'use client';

import Link from 'next/link';
import { useCart } from '@/lib/cart';

export function Header() {
  const cart = useCart();
  return (
    <header className="header">
      <Link href="/" className="logo">
        Next Shop
      </Link>
      <nav>
        <Link href="/">Home</Link>
        <Link href="/cart">
          Cart{cart.count > 0 ? ` (${cart.count})` : ''}
        </Link>
      </nav>
    </header>
  );
}
