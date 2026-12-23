'use client';

import { useState } from 'react';
import Link from 'next/link';
import { notFound, useParams } from 'next/navigation';
import { findProduct, products } from '@/lib/catalog';
import { useCart } from '@/lib/cart';

export default function ProductPage() {
  const params = useParams<{ id: string }>();
  const product = findProduct(params.id);
  const cart = useCart();
  const [selectedSize, setSelectedSize] = useState<string | null>(null);
  const [quantity, setQuantity] = useState(1);
  const [message, setMessage] = useState<string | null>(null);

  if (!product) notFound();

  const related = products.filter((p) => p.category === product.category && p.id !== product.id);

  function addToCart() {
    const size = selectedSize;
    if (!size) {
      setMessage('Pick a size first');
      return;
    }
    cart.add(product!, size, quantity);
    setMessage(`Added ${quantity} × ${product!.name} (${size})`);
  }

  return (
    <div className="product">
      <div className="image" onDoubleClick={() => cart.toggleFavorite(product)}>
        🛍️
      </div>
      <h1>{product.name}</h1>
      <p>
        ${product.price.toFixed(2)} · ★ {product.rating}
      </p>
      <button onClick={() => cart.toggleFavorite(product)}>
        {cart.isFavorite(product) ? '♥ Saved' : '♡ Save'}
      </button>

      <h2>Size</h2>
      <div className="chips">
        {product.sizes.map((size) => (
          <button
            key={size}
            className={size === selectedSize ? 'chip selected' : 'chip'}
            onClick={() => setSelectedSize(size)}
          >
            {size}
          </button>
        ))}
      </div>

      <div className="quantity">
        <button aria-label="Decrease quantity" disabled={quantity <= 1} onClick={() => setQuantity(quantity - 1)}>
          −
        </button>
        <span>{quantity}</span>
        <button aria-label="Increase quantity" onClick={() => setQuantity(quantity + 1)}>
          +
        </button>
      </div>

      <button className="primary" disabled={!product.inStock} onClick={addToCart}>
        {product.inStock ? 'Add to cart' : 'Out of stock'}
      </button>
      {message && (
        <p className="message">
          {message} <Link href="/cart">View cart</Link>
        </p>
      )}

      {related.length > 0 && (
        <section>
          <h2>You may also like</h2>
          <div className="list">
            {related.map((item) => (
              <Link key={item.id} href={`/products/${item.id}`} className="card">
                <h3>{item.name}</h3>
                <p>${item.price}</p>
              </Link>
            ))}
          </div>
        </section>
      )}
    </div>
  );
}
