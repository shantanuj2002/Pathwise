import type { Metadata } from 'next';
import type { ReactNode } from 'react';
import { CartProvider } from '@/lib/cart';
import { Header } from '@/components/Header';
import './globals.css';

export const metadata: Metadata = {
  title: 'Next Shop',
  description: 'A small shop for testing Pathwise on Next.js',
};

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="en">
      <body>
        <CartProvider>
          <Header />
          <main>{children}</main>
        </CartProvider>
      </body>
    </html>
  );
}
