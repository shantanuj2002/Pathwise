'use client';

import { useMemo, useState } from 'react';
import { useRouter } from 'next/navigation';
import { categories, products, sortProducts, type SortOrder } from '@/lib/catalog';
import { useCart } from '@/lib/cart';
import { ProductCard } from '@/components/ProductCard';

export default function HomePage() {
  const router = useRouter();
  const cart = useCart();
  const [selectedCategory, setSelectedCategory] = useState('All');
  const [sortOrder, setSortOrder] = useState<SortOrder>('featured');
  const [onlyInStock, setOnlyInStock] = useState(false);
  const featured = products[products.length - 1];

  const visibleProducts = useMemo(() => {
    const filtered = products
      .filter((p) => selectedCategory === 'All' || p.category === selectedCategory)
      .filter((p) => !onlyInStock || p.inStock);
    return sortProducts(filtered, sortOrder);
  }, [selectedCategory, sortOrder, onlyInStock]);

  return (
    <div>
      <div
        className="banner"
        onClick={() => router.push(`/products/${featured.id}`)}
        onDoubleClick={() => cart.toggleFavorite(featured)}
      >
        Featured: {featured.name} ${featured.price}
      </div>

      <div className="chips">
        {categories.map((category) => (
          <button
            key={category}
            className={category === selectedCategory ? 'chip selected' : 'chip'}
            onClick={() => setSelectedCategory(category)}
          >
            {category}
          </button>
        ))}
      </div>

      <div className="toolbar">
        <label>
          Sort:{' '}
          <select value={sortOrder} onChange={(e) => setSortOrder(e.target.value as SortOrder)}>
            <option value="featured">Featured</option>
            <option value="price_low_high">Price: low to high</option>
            <option value="price_high_low">Price: high to low</option>
            <option value="rating">Top rated</option>
          </select>
        </label>
        <label>
          <input type="checkbox" checked={onlyInStock} onChange={(e) => setOnlyInStock(e.target.checked)} /> Only in
          stock
        </label>
        <button
          onClick={() => {
            setSelectedCategory('All');
            setOnlyInStock(false);
          }}
        >
          Reset filters
        </button>
      </div>

      <div className="list">
        {visibleProducts.map((product) => (
          <ProductCard
            key={product.id}
            product={product}
            isFavorite={cart.isFavorite(product)}
            onOpen={() => router.push(`/products/${product.id}`)}
            onFavorite={() => cart.toggleFavorite(product)}
            onQuickAdd={() => cart.add(product, product.sizes[0])}
          />
        ))}
      </div>
    </div>
  );
}
