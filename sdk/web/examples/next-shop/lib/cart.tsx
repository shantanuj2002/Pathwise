'use client';

import { createContext, useContext, useEffect, useMemo, useState, type ReactNode } from 'react';
import type { Product } from './catalog';

export type CartItem = { product: Product; size: string; quantity: number };

type CartState = {
  items: CartItem[];
  favorites: string[];
  count: number;
  total: number;
  add: (product: Product, size: string, quantity?: number) => void;
  remove: (item: CartItem) => void;
  changeQuantity: (item: CartItem, delta: number) => void;
  toggleFavorite: (product: Product) => void;
  isFavorite: (product: Product) => boolean;
  clear: () => void;
};

const CartContext = createContext<CartState | null>(null);
const storageKey = 'next-shop-cart';

export function CartProvider({ children }: { children: ReactNode }) {
  const [items, setItems] = useState<CartItem[]>([]);
  const [favorites, setFavorites] = useState<string[]>([]);

  useEffect(() => {
    const saved = localStorage.getItem(storageKey);
    if (saved) {
      const data = JSON.parse(saved) as { items: CartItem[]; favorites: string[] };
      setItems(data.items);
      setFavorites(data.favorites);
    }
  }, []);

  useEffect(() => {
    localStorage.setItem(storageKey, JSON.stringify({ items, favorites }));
  }, [items, favorites]);

  const value = useMemo<CartState>(() => {
    const same = (a: CartItem, b: CartItem) => a.product.id === b.product.id && a.size === b.size;
    return {
      items,
      favorites,
      count: items.reduce((sum, item) => sum + item.quantity, 0),
      total: items.reduce((sum, item) => sum + item.product.price * item.quantity, 0),
      add: (product, size, quantity = 1) =>
        setItems((current) => {
          const existing = current.find((i) => i.product.id === product.id && i.size === size);
          if (existing) {
            return current.map((i) => (i === existing ? { ...i, quantity: i.quantity + quantity } : i));
          }
          return [...current, { product, size, quantity }];
        }),
      remove: (item) => setItems((current) => current.filter((i) => !same(i, item))),
      changeQuantity: (item, delta) =>
        setItems((current) =>
          current
            .map((i) => (same(i, item) ? { ...i, quantity: i.quantity + delta } : i))
            .filter((i) => i.quantity > 0),
        ),
      toggleFavorite: (product) =>
        setFavorites((current) =>
          current.includes(product.id) ? current.filter((id) => id !== product.id) : [...current, product.id],
        ),
      isFavorite: (product) => favorites.includes(product.id),
      clear: () => setItems([]),
    };
  }, [items, favorites]);

  return <CartContext.Provider value={value}>{children}</CartContext.Provider>;
}

export function useCart(): CartState {
  const cart = useContext(CartContext);
  if (!cart) throw new Error('useCart must be used inside CartProvider');
  return cart;
}
