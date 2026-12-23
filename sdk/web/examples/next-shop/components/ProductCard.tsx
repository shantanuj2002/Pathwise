'use client';

import { useState } from 'react';
import type { Product } from '@/lib/catalog';

type Props = {
  product: Product;
  isFavorite: boolean;
  onOpen: () => void;
  onFavorite: () => void;
  onQuickAdd: () => void;
};

// One product in the list. The card opens the product; the heart and the
// "more" menu are separate controls.
export function ProductCard({ product, isFavorite, onOpen, onFavorite, onQuickAdd }: Props) {
  const [menuOpen, setMenuOpen] = useState(false);

  return (
    <div className="card" onClick={onOpen}>
      <div>
        <h3>{product.name}</h3>
        <p>{product.category}</p>
        <p>
          ${product.price.toFixed(2)} · ★ {product.rating}
        </p>
        {!product.inStock && <p className="muted">Out of stock</p>}
      </div>
      <div className="card-actions" onClick={(e) => e.stopPropagation()}>
        <button aria-label="Favorite" onClick={onFavorite}>
          {isFavorite ? '♥' : '♡'}
        </button>
        <button aria-label="More" onClick={() => setMenuOpen(!menuOpen)}>
          ⋯
        </button>
        {menuOpen && (
          <div className="menu">
            <button
              disabled={!product.inStock}
              onClick={() => {
                onQuickAdd();
                setMenuOpen(false);
              }}
            >
              Add to cart
            </button>
            <button onClick={onOpen}>View details</button>
          </div>
        )}
      </div>
    </div>
  );
}
